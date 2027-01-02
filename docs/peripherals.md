# 주변장치 레지스터 맵 (SRAM, GPIO, Timer, UART)

**(가정)** 표시는 아직 확정되지 않은 값입니다.

| 블록 | 모듈 | 베이스 주소 (가정) | 크기 (가정) |
|---|---|---|---|
| SRAM | `ahb_sram` | `0x2000_0000` | 16 KB (`ADDR_W=14`) |
| GPIO | `ahb_gpio` | `0x4000_0000` | 4 KB |
| Timer | `ahb_timer` | `0x4000_1000` | 4 KB |
| UART | `ahb_uart` | `0x4000_2000` | 4 KB |

## 공통 버스 동작

- 단일 클럭 `HCLK` 100 MHz (가정), active-low 리셋 `HRESETn` (비동기 assert, 동기 deassert).
- 주소 페이즈는 `HSEL && HREADY && HTRANS[1]`일 때만 래치합니다. IDLE과 BUSY는 무시합니다.
- 모든 슬레이브는 wait state가 없습니다. `HREADYOUT`은 항상 1, `HRESP`는 항상 0(OKAY)입니다.
- 쓰기는 `HADDR[1:0]`과 `HSIZE`로 고른 바이트 레인에만 적용됩니다. 읽기는 정렬된 워드 전체를 돌려줍니다.
- 비정렬 접근은 마스터가 막아야 합니다. 여기서는 하위 주소 비트를 무시합니다.
- 정의되지 않은 오프셋은 읽으면 0이고 쓰기는 무시합니다. SRAM은 크기를 넘는 주소 비트를 무시하므로 범위 검사는 디코더가 합니다.

## SRAM

쓰기는 데이터 페이즈에, 읽기는 주소 페이즈에 BRAM에 들어갑니다. 쓰기 바로 뒤에 같은 워드를 읽으면 쓰인 바이트를 포워딩하므로 wait 없이 새 값이 나옵니다. 파라미터는 `ADDR_W`(log2 바이트 수)와 `INIT_FILE`(선택, `$readmemh`)입니다. 리셋은 메모리 내용을 지우지 않습니다.

## GPIO (`WIDTH=16`, 가정)

| 오프셋 | 이름 | 접근 | 리셋 | 설명 |
|---|---|---|---|---|
| 0x00 | IN | R | - | 핀 입력, 2단 동기화 후 값 |
| 0x04 | OUT | R/W | 0 | 출력 값 |
| 0x08 | DIR | R/W | 0 | 비트별 방향, 1 = 출력 |
| 0x0C | SET | W | - | 1을 쓴 비트의 OUT을 1로 |
| 0x10 | CLR | W | - | 1을 쓴 비트의 OUT을 0으로 |
| 0x14 | TGL | W | - | 1을 쓴 비트의 OUT을 반전 |

포트는 `gpio_i`, `gpio_o`, `gpio_oe`이고 3상 버퍼(IOBUF)는 최상위에 둡니다. 인터럽트와 디바운스는 없습니다 (가정).

## Timer (32비트)

| 오프셋 | 이름 | 접근 | 리셋 | 설명 |
|---|---|---|---|---|
| 0x00 | CTRL | R/W | 0 | [0] EN, [1] PERIODIC, [2] IRQ_EN |
| 0x04 | PRESCALE | R/W | 0 | [15:0], (값+1) 클럭마다 1 증가 |
| 0x08 | COMPARE | R/W | 0xFFFF_FFFF | 비교 값 |
| 0x0C | COUNT | R/W | 0 | 현재 값, 쓰면 프리스케일러도 초기화 |
| 0x10 | STATUS | R/W1C | 0 | [0] MATCH |

COUNT가 COMPARE와 같은 상태에서 다음 틱이 오면 MATCH가 1이 되고 COUNT는 0으로 돌아갑니다. 주기는 `(PRESCALE+1) × (COMPARE+1)` 클럭입니다. PERIODIC=0이면 이때 EN이 자동으로 꺼집니다. 동작 중에 COMPARE를 현재 COUNT보다 작게 바꾸면 카운터가 한 바퀴 돌아야 일치하므로 COUNT도 함께 쓰세요. MATCH는 클리어와 같은 사이클에 다시 발생해도 유지됩니다. `irq = MATCH & IRQ_EN` (레벨).

100 MHz에서 1 ms 주기: PRESCALE=99, COMPARE=999, CTRL=0x7.

## UART (8N1, 송수신 FIFO 각 16바이트, 가정)

| 오프셋 | 이름 | 접근 | 리셋 | 설명 |
|---|---|---|---|---|
| 0x00 | TXDATA | W | - | [7:0]을 송신 FIFO에 넣음 |
| 0x04 | RXDATA | R | 0 | [7:0] 데이터, [8] 유효. 읽으면 한 바이트가 빠짐, 비었으면 0 |
| 0x08 | STATUS | R/W1C | 0x3 | 아래 참조 |
| 0x0C | CTRL | R/W | 0x3 | [0] TX_EN, [1] RX_EN, [2] RX_IRQ_EN, [3] TX_IRQ_EN, [4] LOOPBACK |
| 0x10 | BAUDDIV | R/W | 868 | [15:0] 비트당 클럭 수, 16 이상 권장 |

STATUS: [0] TX FIFO에 자리 있음, [1] 송신 완전히 끝남, [2] 수신 데이터 있음, [3] RX FIFO 가득 참, [4] RX 오버런(W1C), [5] 프레임 에러(W1C), [6] TX 오버런(W1C).

- BAUDDIV는 `HCLK / baud`이고 프레임이 시작될 때 적용됩니다. 리셋 값 868은 100 MHz에서 115200 baud(오차 약 0.01 %)입니다 (가정). `CLK_HZ`, `BAUD` 파라미터로 바꿉니다.
- 수신은 2단 동기화 뒤 비트 중앙을 한 번 샘플링합니다. 프레임 에러가 난 바이트는 버립니다.
- FIFO가 가득 찬 상태에서 들어온 바이트는 버리고 오버런 비트를 세웁니다.
- LOOPBACK=1이면 송신이 내부에서 수신으로 연결되고 `uart_txd` 핀은 1을 유지합니다.
- `irq`는 레벨이며 (RX_IRQ_EN이고 수신 데이터 있음) 또는 (TX_IRQ_EN이고 TX FIFO 비어 있음)입니다.
- RXDATA는 읽기만 해도 상태가 바뀝니다. [7:0] 레인을 포함하지 않는 바이트 읽기는 데이터를 빼지 않습니다.

Timer와 UART의 `irq` 출력은 CPU 인터럽트로 연결됩니다([interrupts.md](interrupts.md)). IRQ_EN을 켜지 않으면 STATUS 폴링으로도 쓸 수 있습니다.

## 시뮬레이션과 합성

```
scripts/run_sim.sh iverilog            # 4종 전체
scripts/run_sim.sh verilator ahb_uart  # 하나만
vivado -mode batch -source scripts/vivado_check.tcl
```

확인한 도구: Icarus Verilog 12.0, Verilator 5.020, Yosys 0.33. `vivado_check.tcl`을 포함해 Vivado 2020.2(xsim, 합성, 타이밍)와 실제 보드에서는 아직 실행하지 않았습니다.
