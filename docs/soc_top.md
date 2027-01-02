# SoC top과 Zybo Z7-20 보드 최상위

**[가정]** 표시는 아직 확정되지 않은 선택입니다.

```
zybo_z7_top (보드)                       constraints/zybo_z7_20.xdc
 ├─ MMCME2_BASE, BUFG   125 MHz → 100 MHz
 ├─ 리셋 동기화기
 └─ soc_top (보드 무관)
     ├─ rv32i_core ── imem
     └─ ahb_lite_bus ── ahb_sram, ahb_gpio, ahb_timer, ahb_uart
```

메모리 맵은 [ahb_lite_bus.md](ahb_lite_bus.md), 레지스터는 [peripherals.md](peripherals.md)에 있습니다.

## 클럭과 리셋

- 보드의 PL 클럭은 125 MHz(K17)입니다. MMCM이 VCO 1000 MHz를 거쳐 100 MHz를 만듭니다.
- 이 클럭은 이더넷 PHY가 만들며, PHY가 리셋되면 멈춥니다. 그래서 `eth_rst_b`를 1로 고정했습니다.
- `btn[0]`을 누르거나 MMCM이 lock되지 않은 동안 리셋입니다. 해제는 3단 동기화기를 거칩니다.

## 보드 연결 [가정]

| 보드 | SoC | 비고 |
|---|---|---|
| LED 0~3 | GPIO [3:0] | DIR이 1인 비트만 켜짐. IN으로 읽으면 출력 값이 보임 |
| 스위치 0~3 | GPIO [7:4] | 입력 |
| 버튼 1~3 | GPIO [10:8] | 입력, 누르면 1, 디바운스 없음 |
| 버튼 0 | 리셋 | |
| LED6 빨강 | `halted` | 핸들러 없이 트랩이 나서 코어가 정지하면 켜짐. 너무 밝아서 듀티 1/8 |
| Pmod JE2 (W16) | `uart_txd` | |
| Pmod JE3 (J15) | `uart_rxd` | 내부 풀업 |

GPIO [15:11]은 0으로 읽힙니다. Timer와 UART의 `irq`는 코어의 인터럽트 입력에 연결되어 있습니다([interrupts.md](interrupts.md)).

보드의 USB-UART는 PS 전용 핀(MIO 48, 49)에 있어 PL에서 쓸 수 없습니다. JE의 핀 순서는 Digilent Pmod USBUART를 윗줄(JE1~JE6)에 꽂는 경우에 맞췄습니다. 다른 어댑터는 3.3 V 신호인지 확인하고 JE2를 어댑터의 RX에, JE3을 TX에, GND를 GND에 연결하세요.

핀 번호는 [Digilent 마스터 XDC](https://github.com/Digilent/digilent-xdc/blob/master/Zybo-Z7-Master.xdc)에서, 클럭과 UART 설명은 [Zybo Z7 매뉴얼](https://reference.digilentinc.com/programmable-logic/zybo-z7/reference-manual)에서 가져왔습니다.

## 데모 프로그램

`sw/imem_init.hex`는 `sw/soc_demo.c`를 빌드한 것이고 Instruction Memory의 초기값입니다.

- UART(115200 8N1)로 `RISC-V SoC`와 SRAM 검사 결과를 출력하고, 받은 글자를 그대로 돌려보냅니다.
- LED가 0.5초마다 1씩 증가합니다. 스위치 3을 켜면 1 ms마다 증가합니다(시뮬레이션용).
- 버튼 1을 누르는 동안 LED에 스위치 값이 나옵니다.

다른 프로그램은 `scripts/build_sw.sh 소스.c`로 빌드합니다(`riscv64-unknown-elf-gcc` 필요). 문자열 상수와 전역 변수는 이 SoC에서 쓸 수 없으므로 링크 단계에서 오류가 납니다.

인터럽트로 동작하는 데모(`sw/irq_demo.c`)와 그 빌드 방법은 [interrupts.md](interrupts.md)에 있습니다.

## 시뮬레이션과 비트스트림

```
scripts/sim_soc.sh iverilog      # 또는 verilator
vivado -mode batch -source scripts/build_zybo.tcl
```

Vivado GUI에서는 다음과 같이 추가합니다.

1. Design source: `rtl/*.v`, top은 `zybo_z7_top`
2. `sw/imem_init.hex`: 파일 종류를 Memory Initialization Files로 지정
3. Constraint: `constraints/zybo_z7_20.xdc`
4. Simulation source: `tb/tb_zybo_z7_top.sv`. hex 경로가 저장소 최상위 기준이므로 xsim에서는 `DEMO_HEX`와 `FAULT_HEX` 매크로에 절대 경로를 주세요. `tb/xilinx_prims_sim.sv`는 Vivado의 MMCM과 이름이 겹치므로 추가하지 마세요.

## 검증 결과

아래 보드 결과와 타이밍은 인터럽트를 추가하기 전 설계의 것입니다. 추가한 뒤의 결과는 [interrupts.md](interrupts.md)에 있습니다.

| 항목 | 도구 | 결과 |
|---|---|---|
| 보드 핀에서 본 전체 SoC (배너, 1 ms LED 주기, 스위치와 버튼, UART 에코, 리셋 버튼, 버스 에러 시 LED6) | Icarus 12.0, Verilator 5.020 | 94개 체크, 오류 0 |
| 일부러 넣은 연결 오류 5종 | Verilator 5.020 | 5종 모두 검출 |
| 합성 (`synth_xilinx`) | Yosys 0.33 | 조합 루프 없음 |
| XDC 핀 번호 17개 | 마스터 XDC와 스크립트로 비교 | 모두 일치 |

시뮬레이션의 MMCM은 간단한 모델입니다. 2026-12-30에 Zybo Z7-20 보드에서 데모 프로그램의 기능 동작을, 2027-01-03에 UART 동작(배너, SRAM 검사 결과, 에코)을 확인했습니다. xsim은 아직 실행하지 않았습니다.

### 100 MHz 타이밍

첫 Vivado 2020.2 빌드는 배선까지 끝났지만 WNS가 -0.175 ns였습니다(WHS +0.037 ns). 넷리스트를 대략 추정해 보면 포워딩 비교 → 분기 비교 → 명령어 인출 enable로 이어지는 경로가 가장 길었습니다. 포워딩 선택을 ID에서 미리 계산하고 분기 판정을 인출 enable에서 뺐으며, 같은 추정에서 최장 경로가 약 24% 짧아졌습니다. 클럭당 동작(사이클 수)은 그대로입니다. 수정 후 빌드에서 비트스트림이 만들어졌습니다. `build_zybo.tcl`은 setup과 hold slack이 모두 0 이상일 때만 비트스트림을 만듭니다.
