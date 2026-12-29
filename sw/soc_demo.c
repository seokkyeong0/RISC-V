// Demo for zybo_z7_top, the default contents of instruction memory.
//  - prints a banner and an SRAM check on the UART (115200 8N1), then echoes
//  - LEDs count up every 500 ms (every 1 ms while sw[3] = 1)
//  - LEDs show the switches while btn[1] is pressed
#include <stdint.h>
#define REG(a) (*(volatile uint32_t *)(a))
#define GPIO_IN      REG(0x40000000)
#define GPIO_OUT     REG(0x40000004)
#define GPIO_DIR     REG(0x40000008)
#define TIMER_CTRL   REG(0x40001000)
#define TIMER_PRE    REG(0x40001004)
#define TIMER_CMP    REG(0x40001008)
#define TIMER_STATUS REG(0x40001010)
#define UART_TX      REG(0x40002000)
#define UART_RX      REG(0x40002004)
#define UART_STATUS  REG(0x40002008)

static void putch(uint32_t c) { while (!(UART_STATUS & 1)) ; UART_TX = c; }

// String literals would land in .rodata, so text is passed four bytes at a time.
#define C4(a, b, c, d) ((uint32_t)(a) | (uint32_t)(b) << 8 | (uint32_t)(c) << 16 | (uint32_t)(d) << 24)
static __attribute__((noinline)) void put4(uint32_t w) { for (; w; w >>= 8) putch(w & 0xFF); }

// Everything above the stack: 0x2000_1000 to 0x2000_3FFF
static int sram_ok(void) {
    volatile uint32_t *const lo = (uint32_t *)0x20001000, *const hi = (uint32_t *)0x20004000;
    for (volatile uint32_t *p = lo; p < hi; p++) *p = ~(uint32_t)p;
    for (volatile uint32_t *p = lo; p < hi; p++) if (*p != ~(uint32_t)p) return 0;
    lo[0] = 0; ((volatile uint8_t *)lo)[1] = 0xA5; ((volatile uint16_t *)lo)[1] = 0x1234;
    return lo[0] == 0x1234A500;
}

int main(void) {
    uint32_t ms = 0, count = 0;
    GPIO_DIR = 0xF;
    put4(C4('R', 'I', 'S', 'C')); put4(C4('-', 'V', ' ', 'S')); put4(C4('o', 'C', '\r', '\n'));
    put4(C4('S', 'R', 'A', 'M')); put4(sram_ok() ? C4(' ', 'O', 'K', '\r') : C4(' ', 'N', 'G', '\r')); putch('\n');

    TIMER_PRE = 99; TIMER_CMP = 999; TIMER_CTRL = 3;     // 1 ms at 100 MHz, periodic
    for (;;) {
        uint32_t in = GPIO_IN, sw = in >> 4 & 0xF;
        if (TIMER_STATUS & 1) {
            TIMER_STATUS = 1;
            if (++ms >= (sw & 8 ? 1u : 500u)) { ms = 0; count++; }
        }
        GPIO_OUT = in >> 8 & 1 ? sw : count;
        uint32_t rx = UART_RX;
        if (rx & 0x100) putch(rx & 0xFF);
    }
}
