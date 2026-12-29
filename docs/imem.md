# Instruction Memory (`imem`)

RV32I 5단 파이프라인용 읽기 전용 명령어 메모리입니다. 동기 읽기 1사이클 지연이며 Block RAM 추론을 목표로 작성했습니다.

## 포트와 파라미터

| 이름 | 방향 | 폭 | 설명 |
|---|---|---|---|
| `clk` | in | 1 | 상승 에지 동작 |
| `imem_en` | in | 1 | 읽기 enable. 0이면 `imem_rdata`가 이전 값을 유지 |
| `imem_addr` | in | 32 | 바이트 주소. `[1:0]`은 무시 |
| `imem_rdata` | out | 32 | 주소를 받은 클럭 에지 이후 유효한 명령어 |

| 파라미터 | 기본값 | 설명 |
|---|---|---|
| `ADDR_WIDTH` | 12 | 워드 주소 비트 수. 크기 = 2^ADDR_WIDTH × 4바이트 (기본 16 KB) |
| `INIT_FILE` | `"imem_init.hex"` | `$readmemh` 파일. 한 줄에 32비트 워드 하나 |

리셋 포트는 없습니다. 리셋 직후의 명령어는 IF/ID의 valid 비트로 무효화합니다.

## IF 단계에 주는 영향

BRAM 출력 레지스터가 IF/ID 레지스터의 명령어 필드 역할을 합니다. 사이클 N에 PC를 주소로 넣으면 명령어는 N+1, 즉 ID 단계에서 나옵니다.

| 사이클 | N | N+1 (`stall`=1) | N+2 | N+3 |
|---|---|---|---|---|
| `pc` | 0x00 | 0x04 | 0x04 | 0x08 |
| `imem_en` | 1 | 0 | 1 | 1 |
| `imem_rdata` (ID) | - | I0 | I0 유지 | I1 |

- **IF/ID:** `imem_rdata`를 다시 레지스터에 넣지 마세요. 한 사이클이 더 늦어져 PC와 어긋납니다. IF/ID에는 `id_pc`와 `id_valid`만 둡니다.
- **스톨:** PC, `id_pc`, `id_valid`를 멈추고 `imem_en = 0`으로 둡니다. enable이 없으면 ID에 있던 명령어가 다음 명령어로 덮어써집니다.
- **플러시:** BRAM 출력은 NOP으로 바꿀 수 없으므로 `id_valid = 0`으로 무효화합니다. ID에서는 `id_valid`가 0이면 레지스터 쓰기, 메모리 접근, 분기를 모두 막아야 합니다.
- **스톨과 플러시가 겹칠 때:** 플러시가 우선입니다. PC는 스톨 중에도 분기 목적지를 받아야 합니다.
- **분기 페널티:** EX에서 분기를 결정하면 2사이클입니다. 명령어를 IF/ID 레지스터에 저장하는 일반 구조와 같습니다.
- **타이밍:** BRAM의 clock-to-out 지연이 ID 단계(디코드, 레지스터 파일 읽기)에 더해집니다. 100 MHz를 만족하는지는 Vivado에서 확인해야 합니다.

```verilog
always @(posedge clk) begin
    if (!rst_n)        pc <= 32'h0;
    else if (redirect) pc <= target;
    else if (!stall)   pc <= pc + 32'd4;

    if (!rst_n || redirect) id_valid <= 1'b0;
    else if (!stall)        id_valid <= 1'b1;

    if (!stall)        id_pc <= pc;
end
// imem: .imem_en(!stall), .imem_addr(pc), .imem_rdata(id_instr)
```

이 동작은 `tb/tb_imem.sv`의 6번 테스트에서 확인합니다.

## hex 파일

UG901은 초기화 파일의 줄 수가 메모리 깊이와 같아야 하고, 주석 같은 다른 내용이 없어야 한다고 설명합니다. 그래서 `imem_test.hex`는 64줄을 모두 채웠고, 어셈블리는 `imem_test.lst`에 따로 두었습니다. 짧은 파일은 시뮬레이션에서 나머지가 NOP으로 채워지지만, Vivado에서의 동작은 확인하지 못했습니다. 기본 크기로 합성하려면 4096줄짜리 `imem_init.hex`가 필요하며, 아직 만들지 않았습니다.

출처: [Specifying RAM Initial Contents (UG901)](https://docs.amd.com/r/en-US/ug901-vivado-synthesis/Specifying-RAM-Initial-Contents-in-an-External-Data-File), [ROM_STYLE (UG901)](https://docs.amd.com/r/2022.1-English/ug901-vivado-synthesis/ROM_STYLE)

## 가정 (미확정)

- 크기 16 KB. RAMB36 4개로 예상하며 XC7Z020에는 [140개](https://www.mouser.lt/pdfDocs/cost-optimized-product-selection-guide.pdf)가 있습니다.
- 시작 주소와 리셋 PC는 `0x0000_0000`. 메모리 크기를 넘는 주소는 상위 비트를 무시해 앞쪽으로 되돌아갑니다.
- 정렬되지 않은 PC의 예외는 CPU가 처리합니다.
- 버스에 연결되지 않은 읽기 전용입니다. `lw`로 이 메모리의 상수(`.rodata`)를 읽을 수 없고, 실행 중 프로그램 교체도 안 됩니다.

## 검증 결과

| 항목 | 도구 | 결과 |
|---|---|---|
| 셀프체크 테스트벤치 | Icarus Verilog 12.0 | 1175개 체크, 오류 0 |
| 같은 테스트벤치 | Verilator 5.020 | 1175개 체크, 오류 0 |
| 일부러 넣은 버그 5종 | Icarus Verilog 12.0 | 5종 모두 테스트벤치가 검출 |
| BRAM 매핑 (16 KB, 무작위 데이터) | Yosys 0.33 `synth_xilinx` | RAMB36E1 4개, LUT/FF 0개 |

**Vivado 2020.2에서는 실행하지 않았습니다.** XSim 실행, BRAM 추론, hex 초기화 반영, 100 MHz 타이밍, 보드 동작이 남아 있습니다. Yosys 결과는 Vivado의 추론 결과를 보장하지 않습니다.

## 실행

`tb/` 폴더에서 실행합니다.

```
iverilog -g2012 -o tb_imem.vvp ../rtl/imem.v tb_imem.sv && vvp tb_imem.vvp
```

Vivado에서는 `.hex` 파일을 프로젝트에 추가하고 파일 종류를 Memory Initialization Files로 지정하세요. 합성 후 `report_utilization`에서 Block RAM Tile이 4인지 확인하면 됩니다.
