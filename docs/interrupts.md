# 트랩과 인터럽트

`rv32i_core`는 RISC-V machine mode의 트랩(예외와 인터럽트)을 지원합니다. CSR과 트랩 진입/복귀는 `rtl/rv32i_csr.v`, 파이프라인 연결은 `rtl/rv32i_core.v`에 있습니다.
**[가정]** 표시는 아직 확정되지 않은 선택입니다.

## 인터럽트 소스 [가정]

| 장치 | 코어 포트 | `mie`/`mip` 비트 | `mcause` | 요청을 내리는 방법 |
|---|---|---|---|---|
| Timer | `irq_timer` | 7 (MTIE/MTIP) | `0x8000_0007` | Timer STATUS에 1을 씀 |
| UART | `irq_external` | 11 (MEIE/MEIP) | `0x8000_000B` | RX FIFO를 빌 때까지 읽음 (TX 인터럽트는 FIFO를 채우거나 TX_IRQ_EN을 끔) |

- 두 요청이 함께 있으면 external(UART)이 먼저입니다.
- 외부 소스가 UART 하나라서 PLIC는 없습니다. GPIO 인터럽트와 software 인터럽트(MSIP)도 없습니다.
- 요청은 레벨 신호입니다. 핸들러가 장치의 요청을 내리지 않고 `mret`하면 바로 다시 인터럽트가 걸립니다.
- 요청 핀은 `clk`에 동기여야 합니다. 코어 안에서 한 번 더 레지스터를 거쳐 `mip`이 됩니다.

## CSR

| 주소 | 이름 | 구현된 비트 | 리셋 |
|---|---|---|---|
| 0x300 | `mstatus` | [3] MIE, [7] MPIE. MPP는 항상 11 | `0x1800` |
| 0x304 | `mie` | [7] MTIE, [11] MEIE | 0 |
| 0x305 | `mtvec` | [31:2]. direct mode만 지원 | 0 |
| 0x340 | `mscratch` | 32비트 | 0 |
| 0x341 | `mepc` | [31:2] | 0 |
| 0x342 | `mcause` | [31] 인터럽트, [3:0] 코드 | 0 |
| 0x344 | `mip` | [7] MTIP, [11] MEIP. 읽기 전용 | 0 |
| 0x301 | `misa` | `0x4000_0100` (RV32I), 쓰기 무시 | |
| 0x310, 0x343, 0xF11~0xF15 | `mstatush`, `mtval`, ID 레지스터 | 0으로 읽힘 | |

없는 CSR(`mcycle`, `minstret` 포함)을 접근하거나 읽기 전용 CSR(주소 [11:10] = 11)에 쓰면 illegal instruction입니다. `mtval`이 항상 0이므로 오류 주소는 `mepc`의 명령으로 알아내야 합니다. WFI는 NOP입니다.

## 동작

| 사건 | 하드웨어가 하는 일 |
|---|---|
| 트랩 진입 | `mepc` ← 해당 명령의 PC, `mcause` ← 원인, MPIE ← MIE, MIE ← 0, PC ← `mtvec` |
| `mret` | MIE ← MPIE, MPIE ← 1, PC ← `mepc` |

- 인터럽트는 EX 단계의 명령 자리에서 처리합니다. 조건은 `EX valid && MIE && (mip & mie)`입니다. 그 명령은 실행되지 않고 `mepc`에 저장되어 `mret` 뒤에 실행됩니다.
- 앞선 명령은 모두 완료되고, 뒤따르는 명령은 효과가 없습니다. 버스 접근은 MEM에서 시작하므로 취소되는 접근이 버스에 나가지 않습니다.
- 우선순위: MEM의 버스 에러(더 오래된 명령) > 인터럽트 > EX의 예외
- 예외의 `mepc`는 예외를 일으킨 명령 자신입니다. ECALL 다음으로 돌아가려면 핸들러가 `mepc`에 4를 더해야 합니다.
- CSR은 EX에서 읽고 씁니다. 다음 명령은 항상 새 값을 봅니다. 예를 들어 `csrci mstatus, 8` 다음 명령부터는 인터럽트가 걸리지 않습니다.
- 점프는 레지스터를 한 번 거칩니다(`sys_redirect`). 트랩 진입과 `mret` 모두 EX가 3사이클 비며, 분기보다 1사이클 많습니다.

### 핸들러가 없을 때 [가정]

`mtvec`이 0(리셋 값)인 동안 트랩이 나면 이전처럼 코어가 정지하고 `halted`(보드의 LED6)가 켜집니다. 주소 0은 리셋 위치라 핸들러로 쓸 수 없기 때문입니다. 이 동작은 RISC-V 표준에는 없습니다.

## 소프트웨어

`sw/irq_demo.c`가 완전한 예제입니다. 순서는 `mtvec` 설정 → 장치의 IRQ_EN → `mie` → `mstatus.MIE`입니다.

- 핸들러에는 `__attribute__((interrupt("machine"), aligned(4)))`를 붙입니다. 컴파일러가 쓰는 레지스터를 저장하고 `mret`으로 끝냅니다.
- 핸들러와 `main()`이 함께 쓰는 변수는 `volatile`이어야 합니다. 전역 변수를 쓸 수 없어 SRAM의 정해진 주소를 씁니다.
- 중첩 인터럽트를 쓰려면 핸들러가 `mepc`와 `mstatus`를 먼저 저장한 뒤 MIE를 켜야 합니다.

## 데모

| 조작 | 동작 | 처리 |
|---|---|---|
| 그대로 두기 | 0.5초마다 LED 증가 (스위치 3을 켜면 1 ms) | 타이머 인터럽트 |
| UART로 글자 보내기 | 그대로 돌아옴 | UART 인터럽트 |
| 버튼 1 누르기 | UART에 `E` 출력 | ECALL 예외 |
| 버튼 2 누르고 있기 | LED와 에코가 멈추고, 떼면 밀린 글자가 나옴 | `mstatus.MIE = 0` |

```
scripts/build_sw.sh sw/irq_demo.c sw/irq_demo.hex
scripts/sim_soc.sh iverilog irq          # 또는 verilator irq
```

Vivado Tcl Console에서 이 프로그램으로 비트스트림을 만들려면 `imem_hex`를 먼저 지정합니다.

```
catch {close_project}
set imem_hex sw/irq_demo.hex
source <저장소>/scripts/build_zybo.tcl
```

`unset imem_hex` 뒤에는 다시 기본 데모(`sw/imem_init.hex`)로 빌드됩니다.

## 검증 결과

| 항목 | 도구 | 결과 |
|---|---|---|
| 코어 테스트벤치: 기존 시험, CSR, 예외 10종, 매 사이클 인터럽트(304개 프로그램), 트랩을 섞은 무작위 프로그램 | Icarus 12.0, Verilator 5.020 | 오류 0 |
| SoC에서 `irq_demo` (보드 핀 기준) | Icarus 12.0, Verilator 5.020 | 29개 체크, 오류 0 |
| 기존 SoC 데모 | Verilator 5.020 | 94개 체크, 오류 0 |
| 타이밍 추정 (`synth_xilinx`, `sta`, 배선 지연 제외) | Yosys 0.33 | 최장 경로 4.33 → 4.36 ns로 거의 같음 |

코어 테스트벤치의 명령어 모델은 모든 명령마다 인터럽트가 걸려야 했는지를 따로 계산하므로, 늦거나 빠지거나 잘못 걸린 인터럽트도 오류로 잡힙니다. Vivado 2020.2 빌드와 실제 보드에서는 아직 확인하지 않았습니다.
