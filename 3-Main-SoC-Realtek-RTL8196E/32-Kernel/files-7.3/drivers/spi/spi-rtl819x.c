// SPDX-License-Identifier: GPL-2.0
/*
 * SPI controller driver for Realtek RTL819x SoCs
 *
 * Adapted from Weijie Gao's out-of-tree RTL819x SPI driver and
 * modernized for 6.x:
 * - devm_spi_alloc_host() to avoid leaks
 * - readl_poll_timeout() to bound every hardware wait
 * - per-transfer clock divisor selection from speed_hz
 * - CS parked ALL_HIGH in every unexpected case
 * - devm-ordered teardown and shutdown quiesce the hardware safely
 * - wear statistics of the SPI NOR on CS0 (erases per 64 KiB block, bytes
 *   programmed) in sysfs
 *
 * This controller is the only path to the SPI NOR holding all four
 * flash partitions — see AUDIT.md/DESIGN.md next to this file for the
 * storage-gate validation rules before changing anything here.
 */

#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/spinlock.h>
#include <linux/platform_device.h>
#include <linux/io.h>
#include <linux/bitops.h>
#include <linux/spi/spi.h>
#include <linux/clk.h>
#include <linux/err.h>
#include <linux/of.h>
#include <linux/iopoll.h>
#include <linux/unaligned.h>

#define DRIVER_NAME "realtek-spi"
#define DRV_VERSION "1.3"

/* Registers */
#define RTK_SPI_CONFIG_OFFSET 0x00
#define RTK_SPI_CONTROL_STATUS_OFFSET 0x08
#define RTK_SPI_DATA_OFFSET 0x0c

/* CONFIG bits */
#define RTK_SPI_CLK_DIV_SHIFT 29 /* 3 bits: index 0..7 */
#define RTK_SPI_READ_BYTE_ORDER BIT(28)
#define RTK_SPI_WRITE_BYTE_ORDER BIT(27)
#define RTK_SPI_CS_DESELECT_TIME_SHIFT 22 /* 5 bits, 0..31 */

/* CONTROL/STATUS bits */
#define RTK_SPI_CS_0_HIGH BIT(31)
#define RTK_SPI_CS_1_HIGH BIT(30)
#define RTK_SPI_CS_ALL_HIGH (RTK_SPI_CS_0_HIGH | RTK_SPI_CS_1_HIGH)
#define RTK_SPI_DATA_LENGTH_SHIFT 28 /* 2 bits: (len-1) */
#define RTK_SPI_READY BIT(27)

/*
 * SPI NOR commands the wear statistics recognise. The flash on CS0 is 16 MiB:
 * a command byte followed by a 24-bit address, whose top byte is the 64 KiB
 * block number.
 */
#define RTK_NOR_CMD_PP 0x02 /* page program */
#define RTK_NOR_CMD_BE_4K 0x20 /* erase 4 KiB */
#define RTK_NOR_CMD_BE_32K 0x52 /* erase 32 KiB */
#define RTK_NOR_CMD_SE 0xd8 /* erase 64 KiB */
#define RTK_NOR_HDR_LEN 4 /* command + 24-bit address */
#define RTK_NOR_BLOCKS 256 /* 64 KiB blocks in a 24-bit address space */

/* Available divisors: parent_clk / {2,4,6,8,10,12,14,16} */
static const u32 realtek_spi_clk_div_table[] = { 2, 4, 6, 8, 10, 12, 14, 16 };

struct realtek_spi_data {
	struct spi_controller *master;
	void __iomem *base;
	u32 ioc_base;
	struct clk *clk; /* optional */
	u32 parent_rate; /* Hz */
	bool quiesced;
	/* Wear statistics since boot. New fields go below this line: the
	 * fields above keep their offsets, hence the code that uses them.
	 */
	u32 nor_erases[RTK_NOR_BLOCKS]; /* erase commands per 64 KiB block */
	u32 nor_erase_total;
	u64 nor_program_bytes;
};

static void realtek_spi_quiesce(void *data);

#ifdef CONFIG_CPU_BIG_ENDIAN
static inline u32 realtek_spi_make_data(u32 data, u32 bytes)
{
	return data << ((4 - bytes) << 3);
}
static inline u32 realtek_spi_resolve_data(u32 data, u32 bytes)
{
	return data >> ((4 - bytes) << 3);
}
#else
static inline u32 realtek_spi_make_data(u32 data, u32 bytes)
{
	return data;
}
static inline u32 realtek_spi_resolve_data(u32 data, u32 bytes)
{
	return data;
}
#endif

static inline u32 rtk_rr(struct realtek_spi_data *rsd, unsigned reg)
{
	return ioread32(rsd->base + reg);
}

static inline void rtk_wr(struct realtek_spi_data *rsd, unsigned reg, u32 val)
{
	iowrite32(val, rsd->base + reg);
}

static int rtk_wait_ready(struct realtek_spi_data *rsd)
{
	u32 v;
	/* 10 ms timeout, poll every ~1 µs */
	return readl_poll_timeout(rsd->base + RTK_SPI_CONTROL_STATUS_OFFSET, v,
				  v & RTK_SPI_READY, 1, 10000);
}

static void rtk_set_txrx_size(struct realtek_spi_data *rsd, u32 size)
{
	rtk_wr(rsd, RTK_SPI_CONTROL_STATUS_OFFSET,
	       rsd->ioc_base | ((size - 1) << RTK_SPI_DATA_LENGTH_SHIFT));
}

static void rtk_set_default_config(struct realtek_spi_data *rsd, u32 div_idx)
{
	u32 cfg = (div_idx << RTK_SPI_CLK_DIV_SHIFT) |
		  (31 << RTK_SPI_CS_DESELECT_TIME_SHIFT); /* max deselect */

#ifdef CONFIG_CPU_BIG_ENDIAN
	cfg |= RTK_SPI_READ_BYTE_ORDER | RTK_SPI_WRITE_BYTE_ORDER;
#endif
	rtk_wr(rsd, RTK_SPI_CONFIG_OFFSET, cfg);
}

static u32 rtk_choose_div_idx(struct realtek_spi_data *rsd, u32 hz)
{
	u32 parent = rsd->parent_rate ? rsd->parent_rate : 200000000;
	u32 best_idx =
		ARRAY_SIZE(realtek_spi_clk_div_table) - 1; /* 16 by default */
	u32 i;

	if (!hz) /* fallback */
		return best_idx;

	for (i = 0; i < ARRAY_SIZE(realtek_spi_clk_div_table); i++) {
		u32 div = realtek_spi_clk_div_table[i];
		u32 rate = parent / div;
		if (rate <= hz) {
			best_idx = i;
			break;
		}
	}
	return best_idx;
}

static void realtek_spi_set_cs(struct spi_device *spi, bool cs_high)
{
	struct realtek_spi_data *rsd = spi_controller_get_devdata(spi->controller);

	if (cs_high) {
		/* Deselect: park the whole bus, both lines high. Writing
		 * only the addressed CS bit here would actively drive the
		 * *other* line low (= selected) for as long as the bus
		 * idles — audit SPI-001.
		 */
		rsd->ioc_base = RTK_SPI_CS_ALL_HIGH;
	} else {
		/* Select: drive the addressed line low by raising only the
		 * other one (active-low convention of this block).
		 */
		switch (spi_get_chipselect(spi, 0)) {
		case 0:
			rsd->ioc_base = RTK_SPI_CS_1_HIGH;
			break;
		case 1:
			rsd->ioc_base = RTK_SPI_CS_0_HIGH;
			break;
		default:
			rsd->ioc_base = RTK_SPI_CS_ALL_HIGH;
			break;
		}
	}

	rsd->ioc_base |= RTK_SPI_READY;
	rtk_wr(rsd, RTK_SPI_CONTROL_STATUS_OFFSET, rsd->ioc_base);
}

static int rtk_read(struct realtek_spi_data *rsd, u8 *buf, unsigned len)
{
	int ret;

	if (!IS_ALIGNED((unsigned long)buf, 4)) {
		rtk_set_txrx_size(rsd, 1);
		while (!IS_ALIGNED((unsigned long)buf, 4) && len) {
			ret = rtk_wait_ready(rsd);
			if (ret)
				return ret;
			*buf = realtek_spi_resolve_data(
				rtk_rr(rsd, RTK_SPI_DATA_OFFSET), 1);
			buf++;
			len--;
		}
	}

	rtk_set_txrx_size(rsd, 4);
	while (len >= 4) {
		ret = rtk_wait_ready(rsd);
		if (ret)
			return ret;
		put_unaligned(realtek_spi_resolve_data(
			rtk_rr(rsd, RTK_SPI_DATA_OFFSET), 4), (u32 *)buf);
		buf += 4;
		len -= 4;
	}

	rtk_set_txrx_size(rsd, 1);
	while (len) {
		ret = rtk_wait_ready(rsd);
		if (ret)
			return ret;
		*buf = realtek_spi_resolve_data(
			rtk_rr(rsd, RTK_SPI_DATA_OFFSET), 1);
		buf++;
		len--;
	}

	return 0;
}

static int rtk_write(struct realtek_spi_data *rsd, const u8 *buf, unsigned len)
{
	int ret;

	if (!IS_ALIGNED((unsigned long)buf, 4)) {
		rtk_set_txrx_size(rsd, 1);
		while (!IS_ALIGNED((unsigned long)buf, 4) && len) {
			rtk_wr(rsd, RTK_SPI_DATA_OFFSET,
			       realtek_spi_make_data(*buf, 1));
			ret = rtk_wait_ready(rsd);
			if (ret)
				return ret;
			buf++;
			len--;
		}
	}

	rtk_set_txrx_size(rsd, 4);
	while (len >= 4) {
		rtk_wr(rsd, RTK_SPI_DATA_OFFSET,
		       realtek_spi_make_data(get_unaligned((const u32 *)buf), 4));
		ret = rtk_wait_ready(rsd);
		if (ret)
			return ret;
		buf += 4;
		len -= 4;
	}

	rtk_set_txrx_size(rsd, 1);
	while (len) {
		rtk_wr(rsd, RTK_SPI_DATA_OFFSET,
		       realtek_spi_make_data(*buf, 1));
		ret = rtk_wait_ready(rsd);
		if (ret)
			return ret;
		buf++;
		len--;
	}

	return 0;
}

/* noinline: called by the accounting wrapper below, and must stay the
 * standalone function it was when the SPI core called it directly.
 */
static noinline int realtek_spi_transfer_one(struct spi_controller *master,
					     struct spi_device *spi,
					     struct spi_transfer *xfer)
{
	struct realtek_spi_data *rsd = spi_controller_get_devdata(master);
	u32 hz = xfer->speed_hz ? xfer->speed_hz :
				  (spi->max_speed_hz ? spi->max_speed_hz :
						       master->max_speed_hz);
	u32 div_idx = rtk_choose_div_idx(rsd, hz);

	/* No divisor reaches a request below parent/16 (12.5 MHz at the
	 * 200 MHz LX clock); the fallback then runs the wire *above* the
	 * requested ceiling — audit SPI-004. No such device exists today
	 * (the flash runs at 25 MHz, divisor 8 exact); warn if one shows up.
	 */
	if (hz && (rsd->parent_rate / realtek_spi_clk_div_table[div_idx]) > hz)
		dev_warn_once(&spi->dev,
			      "%u Hz below divisor range, overclocking to %u Hz\n",
			      hz,
			      rsd->parent_rate / realtek_spi_clk_div_table[div_idx]);

	/* Program the clock and CS deselect timing for this transfer */
	rtk_set_default_config(rsd, div_idx);
	xfer->effective_speed_hz =
		rsd->parent_rate / realtek_spi_clk_div_table[div_idx];

	/* Full-duplex transfers never reach us: the core filters them at
	 * validation time for SPI_CONTROLLER_HALF_DUPLEX controllers.
	 */

	if (xfer->tx_buf)
		return rtk_write(rsd, (const u8 *)xfer->tx_buf, xfer->len);

	if (xfer->rx_buf)
		return rtk_read(rsd, (u8 *)xfer->rx_buf, xfer->len);

	return 0;
}

/*
 * Wear statistics of the SPI NOR.
 *
 * The SPI NOR layer has no native path on this controller, so each flash
 * operation reaches us as one message of plain transfers: command byte,
 * address, then data. Looking at a message when its first transfer comes in
 * is enough to count what wears the flash: erase commands, per 64 KiB block,
 * and the data bytes of page programs. The counts start at zero at boot.
 *
 * Everything here goes to .text.unlikely, for placement and not because it
 * runs rarely (the wrapper runs on every transfer). That text is linked ahead
 * of the page-aligned main text, in a region with spare room, so this code
 * moves no other function: the network hot paths, linked after this driver,
 * keep the I-cache colours they were benchmarked with. The section is named
 * explicitly instead of using __cold, because GCC extends __cold to the
 * functions a cold function is the only caller of, and would move
 * realtek_spi_transfer_one() out of the main text. See DESIGN.md §7 before
 * adding code to this file.
 */
#define __rtk_stats_text __section(".text.unlikely.rtk_nor_stats")

static void __rtk_stats_text rtk_nor_account(struct realtek_spi_data *rsd,
					     struct spi_message *msg)
{
	struct spi_transfer *t;
	u8 hdr[RTK_NOR_HDR_LEN];
	unsigned int n = 0, data = 0;

	list_for_each_entry(t, &msg->transfers, transfer_list) {
		const u8 *p = t->tx_buf;
		unsigned int len = t->len;

		if (!p)
			return; /* a read phase: neither an erase nor a program */
		for (; len && n < RTK_NOR_HDR_LEN; len--)
			hdr[n++] = *p++;
		data += len;
	}
	if (n < RTK_NOR_HDR_LEN)
		return;

	switch (hdr[0]) {
	case RTK_NOR_CMD_SE:
	case RTK_NOR_CMD_BE_32K:
	case RTK_NOR_CMD_BE_4K:
		/* A partial erase counts as one erase of its 64 KiB block:
		 * an over-estimate, never an under-estimate.
		 */
		rsd->nor_erases[hdr[1]]++;
		rsd->nor_erase_total++;
		break;
	case RTK_NOR_CMD_PP:
		rsd->nor_program_bytes += data;
		break;
	}
}

static int __rtk_stats_text
realtek_spi_transfer_one_acct(struct spi_controller *master,
			      struct spi_device *spi, struct spi_transfer *xfer)
{
	struct spi_message *msg = master->cur_msg;

	if (msg && list_is_first(&xfer->transfer_list, &msg->transfers) &&
	    !spi_get_chipselect(spi, 0))
		rtk_nor_account(spi_controller_get_devdata(master), msg);

	return realtek_spi_transfer_one(master, spi, xfer);
}

static ssize_t __rtk_stats_text
nor_erase_total_show(struct device *dev, struct device_attribute *attr,
		     char *buf)
{
	struct realtek_spi_data *rsd = dev_get_drvdata(dev);

	return sysfs_emit(buf, "%u\n", rsd->nor_erase_total);
}
static DEVICE_ATTR_RO(nor_erase_total);

static ssize_t __rtk_stats_text
nor_program_bytes_show(struct device *dev, struct device_attribute *attr,
		       char *buf)
{
	struct realtek_spi_data *rsd = dev_get_drvdata(dev);

	return sysfs_emit(buf, "%llu\n", rsd->nor_program_bytes);
}
static DEVICE_ATTR_RO(nor_program_bytes);

/* One "<block> <erases>" line per 64 KiB block erased since boot. A table in
 * one file is not the sysfs norm; 256 files would be worse. The worst case,
 * 256 lines of 15 characters, fits the page.
 */
static ssize_t __rtk_stats_text
nor_erases_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct realtek_spi_data *rsd = dev_get_drvdata(dev);
	ssize_t len = 0;
	int i;

	for (i = 0; i < RTK_NOR_BLOCKS; i++)
		if (rsd->nor_erases[i])
			len += sysfs_emit_at(buf, len, "%d %u\n", i,
					     rsd->nor_erases[i]);
	return len;
}
static DEVICE_ATTR_RO(nor_erases);

static struct attribute *realtek_spi_attrs[] = {
	&dev_attr_nor_erase_total.attr,
	&dev_attr_nor_program_bytes.attr,
	&dev_attr_nor_erases.attr,
	NULL,
};
ATTRIBUTE_GROUPS(realtek_spi);

static int realtek_spi_probe(struct platform_device *pdev)
{
	struct realtek_spi_data *rsd;
	struct spi_controller *master;
	struct resource *res;
	u32 rate = 0;
	int ret;

	master = devm_spi_alloc_host(&pdev->dev, sizeof(*rsd));
	if (!master)
		return -ENOMEM;

	rsd = spi_controller_get_devdata(master);
	platform_set_drvdata(pdev, rsd);
	rsd->master = master;

	/* Bus number from DT alias "spi<N>", fallback to platform id or 0 */
	{
		int id = of_alias_get_id(pdev->dev.of_node, "spi");
		if (id < 0)
			id = (pdev->id >= 0) ? pdev->id : 0;
		master->bus_num = id;
	}

	master->dev.of_node = pdev->dev.of_node;
	master->num_chipselect = 2;
	/* Truth in advertising (audit SPI-002/-003): the block runs mode 0
	 * only (nothing programs CPOL/CPHA) and moves byte streams only —
	 * let the core reject what the hardware can't do.
	 */
	/*
	 * Mode 0, active-low CS only. The SPI core has already converted its
	 * logical select state to the physical level passed to ->set_cs().
	 * Advertising SPI_CS_HIGH would require per-line idle-polarity tracking
	 * so selecting one active-high device cannot select the other CS.
	 */
	master->mode_bits = 0;
	master->flags = SPI_CONTROLLER_HALF_DUPLEX;
	master->bits_per_word_mask = SPI_BPW_MASK(8);
	master->transfer_one = realtek_spi_transfer_one_acct;
	master->set_cs = realtek_spi_set_cs;

	/* ioremapped regs */
	res = platform_get_resource(pdev, IORESOURCE_MEM, 0);
	rsd->base = devm_ioremap_resource(&pdev->dev, res);
	if (IS_ERR(rsd->base))
		return PTR_ERR(rsd->base);

	/* Clock (optional) */
	rsd->clk = devm_clk_get_optional(&pdev->dev, NULL);
	if (IS_ERR(rsd->clk))
		return PTR_ERR(rsd->clk);
	if (rsd->clk) {
		ret = clk_prepare_enable(rsd->clk);
		if (ret)
			return ret;
		rate = clk_get_rate(rsd->clk);
	}
	if (!rate)
		of_property_read_u32(pdev->dev.of_node, "clock-frequency",
				     &rate);
	if (!rate)
		rate = 200000000; /* fallback: LX bus clock on RTL8196E */
	rsd->parent_rate = rate;

	master->max_speed_hz = rate / 2; /* div=2 */
	master->min_speed_hz = rate / 16; /* div=16 */

	/* Safe config and CS state before anything talks */
	rtk_set_default_config(rsd, ARRAY_SIZE(realtek_spi_clk_div_table) - 1);
	rtk_wr(rsd, RTK_SPI_CONTROL_STATUS_OFFSET,
	       RTK_SPI_CS_ALL_HIGH | RTK_SPI_READY);

	/*
	 * Added before devm_spi_register_controller(): devres unwinds in LIFO
	 * order, so the SPI core first unregisters the controller and drains its
	 * queue, then this action parks CS and disables the clock.
	 */
	ret = devm_add_action_or_reset(&pdev->dev, realtek_spi_quiesce, rsd);
	if (ret)
		return ret;

	ret = devm_spi_register_controller(&pdev->dev, master);
	if (ret)
		return ret;

	dev_info(&pdev->dev, "v" DRV_VERSION " - bus %d, parent %u Hz, %d CS\n",
		 master->bus_num, rsd->parent_rate, master->num_chipselect);

	return 0;
}

static void realtek_spi_quiesce(void *data)
{
	struct realtek_spi_data *rsd = data;

	if (!rsd || rsd->quiesced)
		return;

	/* Park the hardware only after the SPI core has drained its queue. */
	rtk_set_default_config(
		rsd, ARRAY_SIZE(realtek_spi_clk_div_table) - 1);
	rtk_wr(rsd, RTK_SPI_CONTROL_STATUS_OFFSET,
	       RTK_SPI_CS_ALL_HIGH | RTK_SPI_READY);
	if (rsd->clk) {
		clk_disable_unprepare(rsd->clk);
		rsd->clk = NULL;
	}
	rsd->quiesced = true;
}

static void realtek_spi_shutdown(struct platform_device *pdev)
{
	struct realtek_spi_data *rsd = platform_get_drvdata(pdev);

	/* Child devices are shut down before their controller. */
	realtek_spi_quiesce(rsd);
}

static const struct of_device_id realtek_spi_match[] = {
	{ .compatible = "realtek,rtl819x-spi" },
	{ /* sentinel */ }
};
MODULE_DEVICE_TABLE(of, realtek_spi_match);

static struct platform_driver realtek_spi_driver = {
	.driver = {
		.name = DRIVER_NAME,
		.of_match_table = realtek_spi_match,
		.dev_groups = realtek_spi_groups,
	},
	.probe    = realtek_spi_probe,
	.shutdown = realtek_spi_shutdown,
};
module_platform_driver(realtek_spi_driver);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Weijie Gao <hackpascal@gmail.com>");
MODULE_DESCRIPTION("Realtek SoC SPI controller driver (RTL819x)");
MODULE_VERSION(DRV_VERSION);
MODULE_ALIAS("platform:" DRIVER_NAME);
