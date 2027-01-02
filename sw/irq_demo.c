// Interrupt demo for zybo_z7_top. main() never touches the timer, the LEDs or
// the UART receiver after start-up: trap_handler() does all of that.
//  - timer interrupt, every 1 ms : LEDs count up every 500 ms (1 ms while sw[3] = 1)
//  - UART receive interrupt      : echoes the received characters
//  - btn[1]                      : main() executes ECALL, the handler prints 'E'
//  - btn[2] held                 : main() clears mstatus.MIE, so the LEDs and the
//                                  echo stop; pending requests run on release
//  - any other trap              : the core halts and LED6 turns red
// Build: scripts/build_sw.sh sw/irq_demo.c sw/irq_demo.hex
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
#define UART_CTRL    REG(0x4000200C)

#define csr_read(csr)     ({ uint32_t v_; __asm__ volatile("csrr %0, " #csr : "=r"(v_)); v_; })
#define csr_write(csr, v) __asm__ volatile("csrw " #csr ", %0" :: "r"((uint32_t)(v)) : "memory")
#define csr_set(csr, v)   __asm__ volatile("csrs " #csr ", %0" :: "r"((uint32_t)(v)) : "memory")
#define csr_clear(csr, v) __asm__ volatile("csrc " #csr ", %0" :: "r"((uint32_t)(v)) : "memory")
#define MSTATUS_MIE    (1u << 3)
#define MIE_MTIE       (1u << 7)            // timer
#define MIE_MEIE       (1u << 11)           // external = UART
#define CAUSE_IRQ      (1u << 31)
#define CAUSE_TIMER    (CAUSE_IRQ | 7)
#define CAUSE_EXTERNAL (CAUSE_IRQ | 11)
#define CAUSE_ECALL    11u

// Shared by the handler and main(). Global variables are not supported by
// link.ld, so this has a fixed address just above the stack.
struct shared { uint32_t ticks, ms, count; };
#define S ((volatile struct shared *)0x20001000)

static void putch(uint32_t c) { while (!(UART_STATUS & 1)) ; UART_TX = c; }

// interrupt("machine"): saves every register it uses and returns with MRET.
// The CPU has already set mepc and mcause and cleared mstatus.MIE.
static void __attribute__((interrupt("machine"), aligned(4))) trap_handler(void) {
    uint32_t cause = csr_read(mcause);
    if (cause == CAUSE_TIMER) {
        TIMER_STATUS = 1;                   // drop the request, or it fires again after MRET
        S->ticks++;
        if (++S->ms >= (GPIO_IN >> 7 & 1 ? 1u : 500u)) {
            S->ms = 0;
            GPIO_OUT = ++S->count;
        }
    } else if (cause == CAUSE_EXTERNAL) {
        uint32_t rx;
        while ((rx = UART_RX) & 0x100)      // reading until empty drops the request
            putch(rx & 0xFF);
    } else if (cause == CAUSE_ECALL) {
        putch('E');
        csr_write(mepc, csr_read(mepc) + 4);    // return behind the ECALL, not to it
    } else {
        csr_write(mtvec, 0);                // no handler: the next trap halts the core
        __asm__ volatile("ebreak");
    }
}

int main(void) {
    S->ticks = 0; S->ms = 0; S->count = 0;
    GPIO_OUT = 0; GPIO_DIR = 0xF;
    putch('I'); putch('R'); putch('Q'); putch('\r'); putch('\n');

    // 1. Where to go on a trap
    csr_write(mtvec, trap_handler);
    // 2. Let the devices send requests
    TIMER_PRE = 99; TIMER_CMP = 999; TIMER_CTRL = 7;    // 1 ms at 100 MHz, periodic, IRQ_EN
    UART_CTRL = 7;                                      // TX_EN, RX_EN, RX_IRQ_EN
    // 3. Choose the sources, then turn interrupts on
    csr_write(mie, MIE_MTIE | MIE_MEIE);
    csr_set(mstatus, MSTATUS_MIE);

    uint32_t last = 0, btn1 = 0;
    for (;;) {
        if (GPIO_IN >> 9 & 1) {                         // btn[2]
            csr_clear(mstatus, MSTATUS_MIE);
            while (GPIO_IN >> 9 & 1) ;
            csr_set(mstatus, MSTATUS_MIE);
        }
        if (S->ticks - last >= 8) {                     // sample btn[1] every 8 ms (debounce)
            last = S->ticks;
            uint32_t now = GPIO_IN >> 8 & 1;
            if (now && !btn1) __asm__ volatile("ecall" ::: "memory");
            btn1 = now;
        }
    }
}
