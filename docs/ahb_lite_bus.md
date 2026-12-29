# AHB-Lite 메인 버스 v1

CPU 데이터 포트 1개를 슬레이브 4개(SRAM, GPIO, Timer, UART)에 연결합니다. SoC top에서는 `ahb_lite_bus`만 인스턴스하면 됩니다. **[가정]** 표시는 아직 확정되지 않은 항목입니다.

```
CPU dmem ─ ahb_dmem_adapter ─ ahb_master_bridge ─ ahb_lite_interconnect ─ 슬레이브 4개
                                                   (ahb_decoder, ahb_resp_mux, ahb_default_slave)
```

## 메모리 맵 [가정]

| 슬레이브 | 시작 | 끝 | 창 크기 | 파라미터 |
|---|---|---|---|---|
| SRAM | `0x2000_0000` | `0x2000_3FFF` | 16 KB | `SRAM_BASE`, `SRAM_AW`=14 |
| GPIO | `0x4000_0000` | `0x4000_0FFF` | 4 KB | `GPIO_BASE`, `GPIO_AW`=12 |
| Timer | `0x4000_1000` | `0x4000_1FFF` | 4 KB | `TIMER_BASE`, `TIMER_AW`=12 |
| UART | `0x4000_2000` | `0x4000_2FFF` | 4 KB | `UART_BASE`, `UART_AW`=12 |
| default slave | 나머지 전부 | | | 2사이클 ERROR |

`*_AW`는 창 크기의 log2이고, `*_BASE`는 창 크기로 정렬되어야 합니다. Instruction Memory는 버스 밖에 있어서 load로 읽을 수 없습니다. 상수 데이터(`.rodata`)는 SRAM에 있어야 합니다.

## CPU 데이터 포트 [가정]

| 신호 | 방향(버스 기준) | 설명 |
|---|---|---|
| `dmem_req` | in | 요청. `dmem_ready`=1인 클럭 에지까지 아래 요청 신호와 함께 유지 |
| `dmem_we` | in | 1=store, 0=load |
| `dmem_size[1:0]` | in | 00 바이트, 01 하프워드, 10 워드 |
| `dmem_addr[31:0]` | in | 바이트 주소 |
| `dmem_wdata[31:0]` | in | 바이트 레인에 정렬된 쓰기 데이터 |
| `dmem_ready` | out | 전송 완료 (1사이클) |
| `dmem_rdata[31:0]` | out | `dmem_ready`=1일 때 유효. 워드 전체이며 레인 선택과 부호 확장은 CPU가 함 |
| `dmem_err` | out | `dmem_ready`=1일 때 유효. 미할당 주소, 슬레이브 ERROR, 비정렬 접근 |

- 접근당 사이클 수는 2 + wait 수입니다. wait가 없어도 load/store마다 1사이클 스톨이 생깁니다.
- 미할당 주소 접근은 3사이클입니다. 비정렬 접근은 버스에 나가지 않고 2사이클 만에 에러로 끝납니다.
- 리셋 중에는 `dmem_req`가 0이어야 합니다.

`ahb_master_bridge`의 요청/응답 분리 포트(`req_*`, `rsp_*`)를 직접 쓰면 wait가 없을 때 사이클당 1전송이 됩니다. 이때 CPU는 이전 응답을 기다리는 동안 다음 요청을 낼 수 있어야 합니다. 에러 응답 사이클에는 다음 요청을 수락하지 않으므로 CPU가 그 요청을 취소할 수 있습니다.

## 슬레이브 포트

공통 입력: `HCLK`, `HRESETn`, `HADDR[31:0]`, `HTRANS[1:0]`, `HWRITE`, `HSIZE[2:0]`, `HWDATA[31:0]`, `HREADY`
슬레이브별: `HSEL_x`(슬레이브 입력), `HREADYOUT_x`, `HRESP_x`(1비트, 1=ERROR), `HRDATA_x[31:0]`(슬레이브 출력)

1. 주소 페이즈는 `HSEL && HTRANS[1] && HREADY`일 때만 래치합니다.
2. 자기 데이터 페이즈가 아닐 때와 리셋 중에는 `HREADYOUT`=1, `HRESP`=0입니다.
3. `HREADYOUT`과 `HRESP`는 `HSEL`, `HADDR`, `HTRANS`에 조합 논리로 의존하지 않습니다. 의존하면 조합 루프가 생길 수 있습니다.
4. ERROR는 2사이클입니다: (`HRESP`=1, `HREADYOUT`=0) 다음 (`HRESP`=1, `HREADYOUT`=1).
5. 리틀 엔디언입니다. `HWDATA`는 `HADDR[1:0]`과 `HSIZE`가 가리키는 레인만 유효합니다.
6. `HTRANS`는 IDLE과 NONSEQ만, `HBURST`는 SINGLE만 나옵니다. `HMASTLOCK`은 0, `HPROT`은 `4'b0011`로 고정입니다.

## 리셋과 클럭 [가정]

단일 클럭, active-low 리셋, 비동기 assert와 동기 deassert입니다. 리셋 동기화기는 이 블록에 없으므로 SoC top에 필요합니다. 목표 주파수는 임시로 100 MHz입니다.

## 검증

```
scripts/sim_ahb_lite.sh icarus      # Icarus Verilog
scripts/sim_ahb_lite.sh verilator   # Verilator
scripts/sim_ahb_lite.sh xsim        # Vivado xsim (아직 실행해 보지 못함)
```

`tb/tb_ahb_lite.sv`가 CPU 포트 구성(PIPE=0)과 파이프라인 포트 구성(PIPE=1)을 함께 시험합니다. 슬레이브는 실제 주변장치가 아니라 wait와 ERROR를 넣을 수 있는 모델(`tb/ahb_slave_model.sv`)입니다.
