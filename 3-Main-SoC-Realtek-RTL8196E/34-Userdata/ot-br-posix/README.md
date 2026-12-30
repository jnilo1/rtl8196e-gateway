# OpenThread Border Router (POSIX) for RTL8196E

Cross-compilation of [ot-br-posix](https://github.com/openthread/ot-br-posix) for Realtek RTL8196E (Lexra MIPS) with musl libc.

## Status

Tested on the Lidl Silvercrest Zigbee gateway (RTL8196E + EFR32MG1B) with
an IKEA TIMMERFLOTTE Thread sensor commissioned via Home Assistant Companion App.

The gateway runs as Thread Border Router leader with ~20 MB free RAM (out of 32 MB).

## Prerequisites

### 1. EFR32 with OT-RCP firmware

The Silabs EFR32 radio must be flashed with the OpenThread RCP firmware
(see `../../2-Zigbee-Radio-Silabs-EFR32/25-RCP-UART-HW/`).

### 2. Kernel with IPv6 and IEEE 802.15.4

The stock kernel does not include IPv6. You must rebuild with the project config
`../32-Kernel/config-6.18-realtek.txt` which includes:

```
CONFIG_IPV6=y                    # IPv6 networking stack
CONFIG_IPV6_ROUTER_PREF=y        # Router preference
CONFIG_IPV6_MULTIPLE_TABLES=y    # Multiple routing tables
CONFIG_TUN=y                     # TUN/TAP device (used to create wpan0)
CONFIG_FILE_LOCKING=y            # Required by otbr-agent settings
```

Note: **CONFIG_IEEE802154 is *not* required**. On this platform otbr-agent
talks to the EFR32 OT-RCP over UART using spinel-over-HDLC
(`spinel+hdlc+uart:///dev/ttyS1`), so the 802.15.4 stack runs entirely in
userspace + the RCP firmware. The kernel only needs a TUN device to
materialise `wpan0`.

Note: Netfilter is **not** required either — the RTL8196E ethernet driver
is incompatible with it, and `otbr-agent` is built with `OT_FIREWALL=OFF`.

### 3. BusyBox with IPv6 and `ip` command

The BusyBox build must include:

```
CONFIG_FEATURE_IPV6=y           # Core IPv6 support
CONFIG_PING6=y                  # ping6 command
CONFIG_IP=y                     # ip command
CONFIG_IPADDR=y                 # ip addr
CONFIG_IPLINK=y                 # ip link
CONFIG_IPROUTE=y                # ip route
CONFIG_IPNEIGH=y                # ip neigh
```

## Architecture

```
                      Local Network (WiFi/Ethernet)
              Matter Controllers (Google Home, Apple Home...)
                              |
                              | IPv4/IPv6
                              |
    +---------------------------------------------------------+
    |                    RTL8196E Gateway                      |
    |                                                         |
    |  +----------+                          +-----------+    |
    |  |   eth0   |<----- IPv6 routing ----->|   wpan0   |    |
    |  | Ethernet |                          | (TUN/TAP) |    |
    |  +----------+                          +-----+-----+    |
    |       |                                      |          |
    |       |            +--------------+          |          |
    |       +----------->|  otbr-agent  |<---------+          |
    |                    |  - Border Agent                    |
    |                    |  - mDNS/DNS-SD                     |
    |                    |  - REST API (:8081)                |
    |                    |  - IPv6 Router                     |
    |                    +-------+------+                     |
    |                            | Spinel/HDLC (UART)         |
    |                    +-------+------+                     |
    |                    |  Silabs RCP  |                     |
    |                    |  (EFR32)     |                     |
    |                    +-------+------+                     |
    +---------------------------------------------------------+
                                 | 802.15.4 radio
                                 v
    +---------------------------------------------------------+
    |                   Thread Network (mesh)                  |
    |    +---------+    +---------+    +---------+            |
    |    | Matter  |    | Matter  |    | Matter  |            |
    |    | Device  |    | Device  |    | Device  |            |
    |    +---------+    +---------+    +---------+            |
    +---------------------------------------------------------+
```

## Features

### Enabled

| Feature | CMake Option | Description |
|---------|--------------|-------------|
| Border Agent | `OTBR_BORDER_AGENT=ON` | Thread commissioning (Matter/HomeKit compatible) |
| mDNS/DNS-SD | `OTBR_MDNS=openthread` | Built-in implementation (no Avahi needed) |
| SRP Advertising Proxy | (auto) | Service Registration Protocol proxy |
| DNS-SD Discovery Proxy | (auto) | DNS-based service discovery |
| Border Routing | `OTBR_BORDER_ROUTING=ON` | IPv6 routing between Thread and infrastructure |
| REST API | `OTBR_REST=ON` | HTTP API on port 8081 (used by Home Assistant) |
| Commissioner | `OT_COMMISSIONER=ON` | Required by REST API |

### Disabled

| Feature | CMake Option | Reason |
|---------|--------------|--------|
| Firewall | `OT_FIREWALL=OFF` | No netfilter/ipset on RTL8196E |
| D-Bus | `OTBR_DBUS=OFF` | No D-Bus on embedded target |
| Web UI | `OTBR_WEB=OFF` | Reduces binary size |
| Backbone Router | `OTBR_BACKBONE_ROUTER=OFF` | Advanced feature, not needed |
| TREL | `OTBR_TREL=OFF` | Thread Radio Encapsulation Link |
| NAT64 | `OTBR_NAT64=OFF` | Requires TAYGA |
| DNS Upstream | `OTBR_DNS_UPSTREAM_QUERY=OFF` | Advanced feature |

## Build Notes

### Socket path override

The rootfs is read-only (squashfs) with no `/run` directory. The build overrides
the default socket path via compiler flag:

```
-DOPENTHREAD_POSIX_CONFIG_DAEMON_SOCKET_BASENAME='"/tmp/openthread-%s"'
```

This places the Unix socket and lock file in `/tmp/` instead of `/run/`.

### Circular library dependencies

Static linking requires `--start-group`/`--end-group` to resolve circular
dependencies between `openthread-ftd` and `openthread-posix`. The CMake
toolchain file overrides the link command to handle this automatically.

## Building

```bash
./build_otbr.sh
```

Produces statically linked binaries:
- `otbr-agent` (~4.3 MB stripped)
- `ot-ctl` (~57 KB stripped)

## Installing

The binaries are included in the userdata skeleton at `skeleton/usr/bin/`.
They are deployed automatically when building and flashing userdata.

For manual installation via SSH:

```bash
# Replace LINUX_IP with your gateway's IP address
cat build/src/agent/otbr-agent | ssh root@LINUX_IP:8888 'cat > /userdata/usr/bin/otbr-agent && chmod +x /userdata/usr/bin/otbr-agent'
cat build/third_party/openthread/repo/src/posix/ot-ctl | ssh root@LINUX_IP:8888 'cat > /userdata/usr/bin/ot-ctl && chmod +x /userdata/usr/bin/ot-ctl'
```

## Radio Mode Selection

The gateway supports both Zigbee and Thread via `/userdata/etc/radio.conf`:

- **Zigbee** (default): `radio.conf` carries `FIRMWARE_BAUD=<baud>`
  (and optionally chip-identity keys like `FIRMWARE=ncp`); `S50uart_bridge`
  arms the in-kernel UART↔TCP bridge.
- **Thread**: `radio.conf` carries `FIRMWARE_BAUD=<baud>` + `MODE=otbr`;
  `S70otbr` launches `otbr-agent` and `S50uart_bridge` exits early.

The mode is selected automatically by `flash_efr32.sh` based on which
EFR32 firmware you flash; full key reference in
[`../README.md`](../README.md#radioconf-keys-full-reference).

## Usage

### Running otbr-agent

The init script `S70otbr` starts otbr-agent automatically at boot (when in Thread mode):

```bash
# UART-connected RCP on /dev/ttyS1 at 460800 baud (OT-RCP default)
otbr-agent -I wpan0 -B eth0 \
    --rest-listen-address ::0 --rest-listen-port 8081 \
    --vendor-name "Lidl" --model-name "Silvercrest" \
    spinel+hdlc+uart:///dev/ttyS1?uart-baudrate=460800
```

`--vendor-name`/`--model-name` become the `vn`/`mn` TXT records of the
`_meshcop._udp` mDNS service. The values above are the Lidl ones, shown here
because this page documents a hand-run command; on the device `S70otbr` derives
them from the devicetree `model` property, so a Sengled G4 announces
`Sengled`/`E39-G8C` instead.

### Using ot-ctl

```bash
# Connect to running otbr-agent
ot-ctl

# Example commands:
> state           # leader, router, child, disabled...
> dataset active  # Active Thread dataset
> ipaddr          # IPv6 addresses
> child table     # Connected Thread devices
> srp server      # SRP server status
```

### When the radio stops answering

If the radio does not report the end of a transmission within 5 seconds,
`otbr-agent` logs `radio tx timeout`, resets the radio and restores its state
without exiting (`RCP failure detected`, then `Trying to recover (1/3)`). It gives
up, and `keepalive` restarts it, if the reset fails or after 3 failures in a row.
The build sets this with `OT_RCP_RESTORATION_MAX_COUNT`; OpenThread's default is to
exit at the first timeout. The 5 seconds are not shortened, and a device may have to
attach again.

### Logging and log level

`otbr-agent` logs through syslog into `/var/log/messages`, next to the kernel
and the other services:

```
Dec  4 09:01:53 rtl8196e-gw user.info otbr-agent[191]: 00:16:04.666 [I] P-Daemon------: Session socket is ready
```

The letter in brackets is the level of the message. By default the gateway
keeps **warnings and critical messages only** (level 2), so a healthy border
router logs almost nothing — and an event that OpenThread reports as a note or
as information, such as a device attaching or leaving, leaves no trace.

| Level | Letter | Shows |
| --- | --- | --- |
| 1 | `[C]` | critical only |
| 2 | `[W]` | + warnings — **the default** |
| 3 | `[N]` | + notes (role and state changes) |
| 4 | `[I]` | + information (every IPv6 message the mesh forwards, SRP registrations, routing decisions) |
| 5 | `[D]` | accepted, but adds only the echo of `ot-ctl` commands: the OpenThread core is built with information as its most verbose level |

Read and change the level on the running agent:

```bash
ot-ctl log level        # print the current level
ot-ctl log level 4      # raise it to information
ot-ctl log level 2      # back to the default
```

The setting applies to OpenThread and to `otbr-agent`'s own messages alike, and
takes effect immediately. Three things to know before relying on it:

- **It does not persist.** The level returns to 2 every time `otbr-agent`
  starts: at boot, after `S70otbr restart`, and when the supervisor restarts the
  agent after a fault (`keepalive: otbr-agent: exited (code N), restarting` in
  the log). Set it again afterwards. There is no persistent setting.
- **The log is small and lives in RAM.** `/var/log/messages` is a ring of
  6 files of 64 KB, lost at reboot. At level 2 that covers about two weeks; at
  level 4 a busy network fills it much faster, so the oldest lines of an
  incident are overwritten first. Copy the files off the gateway soon after the
  event you are chasing:

  ```bash
  scp -O 'root@<gateway-ip>:/var/log/messages*' .
  ```

  `messages` is the current file, `messages.0` the most recent rotated one.
- **Lower it again when you are done**, so that the warnings that matter are
  not rotated out by routine traffic.

To see what happened *after the fact* without having raised the level,
`ot-ctl history` lists the timestamped records OpenThread keeps in memory
whatever the log level: `ot-ctl history neighbor`, `router`, `netinfo`,
`prefix`, `route` and others.

### Thread dataset persistence

`S70otbr` runs otbr-agent with `--data-path /userdata/thread`, on the JFFS2
flash partition. Everything OpenThread saves is therefore persistent the moment
it is written: the dataset, the key sequence, the frame counters, the child
table, the SRP server port and the border-router prefixes. A reboot, an
`S70otbr restart` and `recover_efr32` all resume from the current state.

On restart, `otbr-agent` automatically re-attaches to the saved network (`--auto-attach=1` default).

Up to v4.8.1 the agent ran from `/tmp/thread` (RAM) and the settings were copied
to flash only when the dataset changed, to spare the flash. Every restart then
resumed from the frame counters and child table of the last dataset change,
which OpenThread does not expect: it stores its counters 1000 frames ahead and
trusts the stored value. The wear this avoided is small — one file of a few
hundred bytes rewritten per update, on a flash rated for 100,000 erase cycles
per block.

A userdata reflash done with `flash_install_rtl8196e.sh` or `flash_remote.sh`
carries `/userdata/thread/` over, so the Thread network survives. Run against a
gateway still on v4.8.1 or older, both scripts take the newer RAM copy instead.
A direct `flash_userdata.sh` from the bootloader preserves nothing: the dataset
is erased and devices need to be re-commissioned.

See also the
[`ot-ctl` cheat sheet](../../../2-Zigbee-Radio-Silabs-EFR32/26-OT-RCP/OT-CTL-CHEATSHEET.md#10-persistence-on-this-gateway-use-case-3-only).

### Flash wear

**Keeping the Thread settings on flash does not wear it out in practice.** On a
border router in service (four routers, a few sleepy children, 17 SRP hosts), the
whole gateway wrote 42 KB a day over ten days. At one erase per 64 KiB written, that
is about 1.2 erases per block and per year, for a flash specified for at least
100,000. Even if every erase fell on the same block, it would last more than 400
years.

The rest of this section explains the figures and how to read them on your own
gateway.

What wears a NOR flash is erasing, and the GD25Q127C is specified for a minimum
of 100,000 program/erase cycles per 64 KiB block. OpenThread rewrites its whole
settings file at each update. Measured on the development gateway with a
285-byte, 8-record file — the size found on a border router in service —
one update writes 2,152 bytes of JFFS2 nodes, so a block is used up, and later
erased, about every 30 updates. JFFS2 takes the next free block each time, so
the erases rotate over the free space of the partition.

The kernel counts the erases, from boot (SPI driver 1.3 or later):

```sh
cd /sys/bus/platform/drivers/realtek-spi/18001200.spi
cat nor_erase_total      # erase commands sent to the flash
cat nor_erases           # "<64 KiB block> <erases>", one line per block erased
cat nor_program_bytes    # bytes programmed
cat /proc/uptime         # seconds the counters cover
```

Blocks 64 to 255 are `/userdata`. The busiest block's count, divided by the
uptime, against 100,000 gives the life of the flash at the current rate.
`ls -i /userdata/thread/` is a second, persistent counter: on `/userdata` each
new file takes the next inode number and every settings update creates one, so
the difference between two readings is the number of files created in between.

## Home Assistant Integration

### Prerequisites

- Home Assistant running on your network (standalone install, Docker, HAOS, etc.)
- **Home Assistant Companion App** installed on your Android phone
- The gateway reachable from both HA and your phone

### 1. Add the OTBR integration

In Home Assistant: **Settings → Devices & Services → Add Integration**

Search for **"Open Thread Border Router"** and add it. Enter the URL:
`http://<LINUX_IP>:8081` (replace with your gateway's IP address).

> Note: HA may auto-discover a **"Thread"** integration via mDNS — this is
> **not** the same thing. You need the **OTBR** integration which connects
> to the REST API and gives full control over the Thread network.

### 2. Add the Matter integration

In Home Assistant: **Settings → Devices & Services → Add Integration**

Search for **"Matter"** and add it. This is required to commission
Matter devices. It should auto-detect the Matter Server if running, otherwise
enter `ws://localhost:5580/ws`.

### 3. Set the Thread network as preferred

Go to **Settings → Devices & Services → Thread → Configure**. Your network
(named "OpenThread-XXXX" by default) should appear. Click on it and select
**"Use as preferred network"**.

This tells Home Assistant to use this Thread network when commissioning Matter devices.

### 4. Sync Thread credentials on the Companion App

The Companion App needs the Thread credentials to commission devices via BLE.
Without this step, commissioning fails with *"Your device requires a Thread border router"*.

In the Companion App:
**Settings → Companion App → Troubleshooting → Sync Thread credentials**

### 5. Commission a Matter device

You need the device's **Matter setup code** — either a QR code or an 11-digit
manual pairing code, printed on the device or its packaging.

In the Companion App:
**Settings → Devices & Services → Add Device → Add Matter device**

Scan the QR code (or enter the manual code). The app will:
1. Connect to the device via **BLE** (your phone's Bluetooth)
2. Transfer the Thread network credentials
3. The device joins the Thread mesh via OTBR
4. The device appears in Home Assistant with its entities

### 6. Verify

Check from the gateway:

```bash
# Connected Thread devices
ot-ctl child table

# OTBR state (should be "leader")
ot-ctl state

# REST API
curl -s http://localhost:8081/node
```

The commissioned device appears in **Settings → Devices & Services → Matter**
with its sensors and controls.

### Commissioning tips

- **BLE timeout**: Matter devices only advertise via BLE for 15-30 minutes after
  factory reset. If the Companion App can't find the device, factory reset it first.
- **Factory reset between attempts**: if commissioning fails, always factory reset
  the device before retrying.
- **Stay close**: BLE has limited range — keep your phone near the device during
  commissioning.
- **"Checking connectivity" hangs**: verify that IPv6 forwarding is enabled on the
  gateway (`cat /proc/sys/net/ipv6/conf/all/forwarding` should return `1`).

### Tested devices

| Device | Type | Commissioning | Result |
|--------|------|---------------|--------|
| IKEA TIMMERFLOTTE | Temperature/humidity sensor | HA Companion App (BLE) | Temperature, humidity, battery OK |
| IKEA BILRESA | Dual button | HA Companion App (BLE) | OK |
| IKEA MYGGSPRAY | Wireless motion sensor | HA Companion App (BLE) | OK |

## Directory Structure

```
ot-br-posix/
├── build_otbr.sh          # Build script
├── README.md              # This file
├── ot-br-posix/           # Cloned source repository (created by script)
└── build/                 # CMake build directory (created by script)
    ├── toolchain-mips-lexra.cmake
    ├── src/agent/otbr-agent
    └── third_party/openthread/repo/src/posix/ot-ctl
```

## References

- [OpenThread Border Router](https://openthread.io/guides/border-router)
- [ot-br-posix GitHub](https://github.com/openthread/ot-br-posix)
- [Thread Specification](https://www.threadgroup.org/)
- [Matter Protocol](https://csa-iot.org/all-solutions/matter/)

## License

ot-br-posix is licensed under BSD-3-Clause.
