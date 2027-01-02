# rv32i_core 인터페이스 (v1)

RV32I 5단 파이프라인(IF-ID-EX-MEM-WB), 단일 이슈, in-order. RTL은 `rtl/rv32i_*.v`, 최상위 모듈은 `rv32i_core`.
**[가정]** 표시는 아직 확정되지 않은 선택입니다.

## 포트

| 포트 | 방향 | 폭 | 설명 |
|---|---|---|---|
| `clk` | in | 1 | 단일 클럭, 상승 에지. 목표 100 MHz [가정] |
| `rst_n` | in | 1 | active-low, 비동기 assert / 동기 deassert [가정]. deassert 동기화는 SoC top이 담당 |
| `imem_en` | out | 1 | 1이면 읽기. 0이면 메모리가 `imem_rdata`를 유지해야 함 |
| `imem_addr` | out | 32 | 바이트 주소, 항상 워드 정렬 |
| `imem_rdata` | in | 32 | `imem_en=1`인 에지의 다음 사이클에 유효(지연 1, wait 없음) |
| `dmem_req` | out | 1 | load/store 요청 |
| `dmem_we` | out | 1 | 1 = store |
| `dmem_size` | out | 2 | 00 바이트, 01 하프워드, 10 워드 (`HSIZE[1:0]`과 같음) |
| `dmem_addr` | out | 32 | 바이트 주소, 항상 크기에 맞게 정렬됨 |
| `dmem_wdata` | out | 32 | 모든 바이트 레인에 복제됨. `HWDATA`로 그대로 사용 가능 |
| `dmem_rdata` | in | 32 | 정렬된 워드 전체. 레인 선택과 부호 확장은 코어가 함 |
| `dmem_ready` | in | 1 | 버스 wait 입력. 0인 동안 파이프라인 전체가 정지 |
| `dmem_err` | in | 1 | `dmem_ready=1`인 사이클에만 유효 |
| `irq_timer` | in | 1 | 타이머 인터럽트 요청. 레벨, `clk`에 동기 |
| `irq_external` | in | 1 | 외부(UART) 인터럽트 요청. 레벨, `clk`에 동기 |
| `halted` | out | 1 | 핸들러 없이(`mtvec`=0) 트랩이 나서 정지. 리셋까지 유지 |
| `trap_cause` | out | 4 | `mcause[3:0]` |
| `trap_pc` | out | 32 | `mepc`. 정지했을 때는 트랩을 일으킨 명령의 PC |

파라미터: `RESET_PC` (기본 `0x0000_0000`) [가정]

## 데이터 포트 규약

- `dmem_req && dmem_ready`인 상승 에지에서 전송이 완료됩니다. 그때까지 요청 신호는 변하지 않습니다.
- 다음 사이클에도 `dmem_req=1`이면 새 요청입니다.
- `dmem_req`는 `dmem_ready`에 조합 의존하지 않습니다. 반대 방향의 조합 의존은 허용됩니다.
- AHB-Lite에서는 주소/데이터 페이즈 때문에 접근당 최소 2사이클(스톨 1)입니다.

## 파이프라인 동작

| 항목 | 동작 | 손실 사이클 |
|---|---|---|
| ALU 결과 의존 | EX/MEM, MEM/WB에서 EX로 포워딩(선택 신호는 ID에서 미리 계산), WB에서 ID로 바이패스 | 0 |
| load-use | 스톨 후 포워딩 (store data 포함) | 1 |
| taken 분기, JAL, JALR | EX에서 판정하고 IF, ID를 플러시 [가정] | 2 |
| not-taken 분기 | not-taken 예측 | 0 |
| 트랩 진입, `mret` | EX에서 판정하고 다음 사이클에 PC를 바꿈 | 3 |
| 데이터 포트 wait | WB를 포함한 전체 정지 | wait 수 |

명령어 메모리의 출력 레지스터가 IF/ID의 명령어 필드 역할을 합니다. IF/ID에는 PC와 valid만 있습니다.

## 예외와 인터럽트

인터럽트, CSR, 트랩 진입과 복귀는 [interrupts.md](interrupts.md)에 있습니다. 트랩은 정밀합니다. 앞선 명령은 모두 완료되고 뒤따르는 명령은 효과가 없습니다. `mtvec`이 0이면 핸들러로 가는 대신 코어가 정지합니다. 예외 코드는 다음과 같습니다.

| `trap_cause` | 원인 |
|---|---|
| 0 | 4바이트 정렬이 아닌 분기/점프 목적지 |
| 2 | illegal instruction (없는 CSR, FENCE.I, M 확장 포함) |
| 3 / 11 | EBREAK / ECALL |
| 4 / 6 | 비정렬 load / store (버스로 나가지 않음) |
| 5 / 7 | load / store 버스 에러 (`dmem_err`) |

FENCE는 NOP입니다. 레지스터 파일은 리셋되지 않으므로 소프트웨어가 초기화해야 합니다.

## 제약

- 데이터 포트로 Instruction Memory를 읽을 수 없습니다. `.rodata`와 `.data` 초기값은 코드로 만들어야 합니다.

## 시뮬레이션

```
scripts/sim_core.sh iverilog         # 또는 verilator, 옵션 +SEEDS=1000 +SEED=1 +DUMP
scripts/sim_core.sh prog             # C 프로그램, imem.v 필요
scripts/sim_core.sh bus              # C 프로그램, imem.v와 AHB-Lite 버스, SRAM 필요
```

Vivado: `rtl/rv32i_*.v`를 design source로, `tb/tb_rv32i_core.sv`를 simulation source로 추가하고 `tb_rv32i_core`를 top으로 둔 뒤 `run -all`을 실행합니다.
`tb_core_prog`와 `tb_core_bus_smoke`는 `imem.v`(뒤의 것은 버스와 SRAM도)가 필요하고, `sw/prog.hex` 경로는 실행 위치 기준입니다.
