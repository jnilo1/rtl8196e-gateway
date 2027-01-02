/**
 * @file uart_diag.c
 * @brief Counters on the UART receive path of the OT-RCP (UART_DIAG=1 builds only)
 *
 * The SDK's receive path fills 128-byte DMA buffers, and an interrupt starts the
 * next one. Meanwhile only the receive buffer of the USART holds incoming bytes. These
 * counters tell how often that interrupt was late, and whether bytes were lost:
 *
 *   done   DMA buffers completed (UART_DIAG_LEGACY=1 only, as wait and full)
 *   wait   ... with at least one byte already waiting in the USART
 *   full   ... with the receive buffer of the USART full
 *   ovf    USART receive overflows: bytes lost because the DMA was not ready
 *   ferr   bytes with a wrong stop bit: noise on the line, not lateness
 *   gap    longest time between two reads of the received bytes by the main loop, in us
 *   fifo   most bytes found waiting at a read
 *
 * With the continuous reception there is no such interrupt: ovf must stay at 0.
 *
 * One line goes to the host log every minute, and at once after an overflow or
 * a line error. gap and fifo restart at each line, the others never do.
 *
 * UART_DIAG_HOLD_US > 0 also masks interrupts for that long every
 * UART_DIAG_HOLD_EVERY_MS, to provoke the fault on a bench. Never on a live network.
 */
#include "uart_diag.h"

#include "em_core.h"
#include "em_device.h"
#include "sl_sleeptimer.h"
#include "sl_udelay.h"
#include "sl_uartdrv_usart_vcom_config.h"

#include <openthread/logging.h>

#ifndef UART_DIAG_HOLD_US
#define UART_DIAG_HOLD_US 0
#endif
#ifndef UART_DIAG_HOLD_EVERY_MS
#define UART_DIAG_HOLD_EVERY_MS 5
#endif
#define REPORT_MS 60000u

static volatile uint32_t sDone, sWait, sFull, sOvf, sFerr;

static void takeErrorFlags(void)
{
    USART_TypeDef *uart = SL_UARTDRV_USART_VCOM_PERIPHERAL;
    uint32_t       flags = uart->IF & (USART_IF_RXOF | USART_IF_FERR);

    if (flags & USART_IF_RXOF)
    {
        sOvf++;
    }
    if (flags & USART_IF_FERR)
    {
        sFerr++;
    }
    uart->IFC = flags;
}

void uartDiagRxDone(uint32_t aStatus)
{
    uint32_t status = SL_UARTDRV_USART_VCOM_PERIPHERAL->STATUS;

    sDone++;
    if (status & USART_STATUS_RXDATAV)
    {
        sWait++;
    }
    if (status & USART_STATUS_RXFULL)
    {
        sFull++;
    }
    /* The driver has already cleared FERR when it reports it here. */
    if (aStatus != 0)
    {
        sFerr++;
    }
    takeErrorFlags();
}

void uartDiagRxPoll(uint16_t aUnread)
{
    static uint32_t sLastTick, sLastReport, sErrors, sMaxGap;
    static uint16_t sMaxFifo;
    static bool     sStarted;
    uint32_t        now = sl_sleeptimer_get_tick_count();
    uint32_t        errors;

    if (!sStarted)
    {
        sStarted    = true;
        sLastTick   = now;
        sLastReport = now;
    }
    if (now - sLastTick > sMaxGap)
    {
        sMaxGap = now - sLastTick;
    }
    sLastTick = now;
    if (aUnread > sMaxFifo)
    {
        sMaxFifo = aUnread;
    }

    CORE_ATOMIC_SECTION(takeErrorFlags(); errors = sOvf + sFerr;)

    if (errors != sErrors || now - sLastReport >= sl_sleeptimer_ms_to_tick(REPORT_MS))
    {
        otLogCritPlat("UART diag: done=%lu wait=%lu full=%lu ovf=%lu ferr=%lu gap=%luus fifo=%u hold=%u",
                      (unsigned long)sDone, (unsigned long)sWait, (unsigned long)sFull, (unsigned long)sOvf,
                      (unsigned long)sFerr,
                      (unsigned long)(((uint64_t)sMaxGap * 1000000u) / sl_sleeptimer_get_timer_frequency()),
                      (unsigned)sMaxFifo, (unsigned)UART_DIAG_HOLD_US);
        sErrors     = errors;
        sLastReport = now;
        sMaxGap     = 0;
        sMaxFifo    = 0;
    }

#if UART_DIAG_HOLD_US > 0
    static uint32_t sLastHold;
    if (now - sLastHold >= sl_sleeptimer_ms_to_tick(UART_DIAG_HOLD_EVERY_MS))
    {
        sLastHold = now;
        CORE_DECLARE_IRQ_STATE;
        CORE_ENTER_CRITICAL();
        sl_udelay_wait(UART_DIAG_HOLD_US);
        CORE_EXIT_CRITICAL();
    }
#endif
}
