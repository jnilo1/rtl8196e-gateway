/**
 * @file uart_diag.h
 * @brief Counters on the UART receive path of the OT-RCP (UART_DIAG=1 builds only)
 */
#ifndef UART_DIAG_H
#define UART_DIAG_H

#include <stdint.h>

/* DMA buffer complete, called from the DMA interrupt before the next transfer starts. */
void uartDiagRxDone(uint32_t aStatus);
/* Main loop reads the FIFO; aUnread = bytes waiting in it. */
void uartDiagRxPoll(uint16_t aUnread);

#define UART_DIAG_RX_DONE(aStatus) uartDiagRxDone(aStatus)
#define UART_DIAG_RX_POLL(aUnread) uartDiagRxPoll(aUnread)

#endif
