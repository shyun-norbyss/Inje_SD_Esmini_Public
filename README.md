# Inje SD × esmini 실습

AVL Scenario Designer 에서 추출한 Cut-In 테스트케이스(OpenSCENARIO, Experiment_1~50)를
오픈소스 시뮬레이터 [esmini](https://github.com/esmini/esmini) 로 일괄 실행하고, PASS/FAIL 결과를 자동으로 정리하는 실습 저장소입니다.

| 경로 | 내용 |
|---|---|
| `Projects/Cut-In-TestCases/Experiment_*.xosc` | 실습용 테스트케이스 50개 (OpenSCENARIO) |
| `Projects/Cut-In-TestCases/Straight 2-lane Highway.xodr` | 시나리오가 사용하는 도로 (OpenDRIVE) |
| `Projects/Cut-In-TestCases/Scenario 1.xosc` | 테스트케이스의 원본(기준) 시나리오 |
| `Projects/Cut-In-TestCases/Scenario_1DeterministicParameterSet.xosc` | Experiment 50개를 만든 파라미터 조합 정의 |
| `Projects/Cut-In-TestCases/run_all.ps1` | 일괄 실행 + 리포트 생성 스크립트 (아래 절차에서 사용) |
| `run_esmini_batch.ps1` | 일괄 실행 스크립트 (경로 자동 탐색 버전, 7장 참고) |
| `esmini-demo_Windows/` | esmini v3.6.0 Windows 배포본 (MPL-2.0) |

---

## esmini 연동 재현(Reproduce) 절차

GitHub 저장소를 그대로 받아 esmini 로 Cut-In 시나리오 50개를 실행하고 PASS/FAIL 리포트를 만드는 절차입니다.
esmini 실행 파일(v3.6.0, Windows)은 저장소에 포함되어 있어 **별도 설치가 필요 없습니다.**

### 0. 준비물

| 항목 | 비고 |
|---|---|
| Windows 10/11 (64bit) | 동봉된 esmini 가 Windows 빌드 |
| Windows PowerShell 5.1 | Windows 기본 탑재 |
| Git | 저장소 클론용 (ZIP 다운로드로 대체 가능) |

AVL Scenario Designer 는 시나리오(.xosc)를 **새로 만들 때만** 필요하며, 아래 재현에는 필요 없습니다.

### 1. 저장소 다운로드

```powershell
git clone https://github.com/shyun-norbyss/Inje_SD_Esmini_Public.git
cd Inje_SD_Esmini_Public
```

> 저장소 크기는 약 150MB 입니다(esmini 바이너리·3D 모델 포함).
> ZIP 으로 받은 경우 압축을 푼 뒤, 파일 속성에서 **차단 해제**를 해 두면 스크립트/exe 실행 경고를 피할 수 있습니다.

이후 모든 명령은 **저장소 루트 폴더**에서 실행한다고 가정합니다.

### 2. esmini 동작 확인 (시나리오 1개)

```powershell
$ESMINI = (Resolve-Path .\esmini-demo_Windows\esmini-demo\bin\esmini.exe).Path

cd .\Projects\Cut-In-TestCases
& $ESMINI --osc Experiment_1.xosc --window 60 60 1280 720 --collision
cd ..\..
```

- 뷰어 창이 뜨고 Ego / Target / Van 1 차량이 직선 2차선 도로에서 주행하면 정상입니다. `Esc` 로 종료합니다.
- 창 없이 확인하려면 `--window 60 60 1280 720` 대신 `--headless --fixed_timestep 0.05` 를 사용합니다.

### 3. 50개 시나리오 일괄 실행

```powershell
$ESMINI = (Resolve-Path .\esmini-demo_Windows\esmini-demo\bin\esmini.exe).Path

powershell -ExecutionPolicy Bypass -File .\Projects\Cut-In-TestCases\run_all.ps1 `
    -EsminiExe $ESMINI -Headless -FixedTimeStep 0.05
```

> **주의: `-EsminiExe` 는 반드시 절대 경로로 넘겨야 합니다.**
> `run_all.ps1` 이 내부에서 작업 폴더를 `Projects\Cut-In-TestCases` 로 바꾸기 때문에,
> `.\esmini-demo_Windows\...` 같은 상대 경로를 주면 모든 시나리오가 `exit=-1` 로 FAIL 처리됩니다.
> 위 예시처럼 `Resolve-Path` 로 절대 경로를 만들어 넘기세요.

주요 옵션:

| 옵션 | 설명 |
|---|---|
| `-EsminiExe <경로>` | (필수) esmini.exe 절대 경로 |
| `-Headless` | 뷰어 창 없이 실행. 생략하면 시나리오마다 창이 뜨고, 시나리오가 끝나거나 `Esc` 를 누르면 다음으로 넘어감 |
| `-FixedTimeStep 0.05` | 고정 타임스텝(초)으로 빠르게 실행. 생략하면 실시간 실행 |
| `-StartIndex`, `-EndIndex` | 실행 범위 (기본 1 ~ 50). 예: `-StartIndex 1 -EndIndex 5` |

### 4. 기대 결과

headless + 0.05초 타임스텝 기준으로 수 초 안에 끝나며, 콘솔 마지막에 아래와 같이 출력되면 재현 성공입니다.

```
Batch completed
OK: 50 / FAIL: 0 / MISSING: 0
Final PASS/FAIL: PASS=40 / FAIL=10
```

- FAIL 10건은 모두 **충돌(collision) 발생**으로 인한 것입니다:
  Experiment_7, 10, 17, 20, 27, 30, 37, 40, 47, 50

판정 기준: esmini exit code 0 **그리고** `.dat` 결과 파일 생성 **그리고** 로그에 충돌 없음 → PASS, 그 외 FAIL.

### 5. 결과물 위치

모두 `Projects/Cut-In-TestCases/results/` 아래에 생성(덮어쓰기)됩니다.

| 경로 | 내용 |
|---|---|
| `dat/Experiment_N.dat` | esmini 주행 기록 (replayer / dat2csv 입력) |
| `logs/Experiment_N.log` | esmini 실행 로그 (충돌 판정에 사용) |
| `summary/run_summary.csv` | 시나리오별 실행 상태·소요 시간 |
| `summary/final_pass_fail.csv` | 시나리오별 PASS/FAIL |
| `summary/final_report.md` | 최종 리포트 (표 + 그래프) |
| `summary/charts/*.png` | PASS/FAIL 파이 차트, 시나리오별 소요 시간 차트 |

### 6. (선택) 결과 다시 보기 / CSV 변환

```powershell
$BIN = (Resolve-Path .\esmini-demo_Windows\esmini-demo\bin).Path
$RES = (Resolve-Path .\esmini-demo_Windows\esmini-demo\resources).Path

# 기록된 주행을 3D 로 재생
& "$BIN\replayer.exe" --file .\Projects\Cut-In-TestCases\results\dat\Experiment_7.dat --res_path $RES --window 60 60 1280 720

# .dat -> .csv 변환 (같은 폴더에 Experiment_7.csv 생성)
& "$BIN\dat2csv.exe" .\Projects\Cut-In-TestCases\results\dat\Experiment_7.dat
```

### 7. (선택) `run_esmini_batch.ps1` 로 실행하기

같은 일괄 실행을 하는 다른 스크립트입니다. esmini.exe 를 자동으로 찾기 때문에 경로 지정 없이 실행할 수 있습니다.

```powershell
powershell -ExecutionPolicy Bypass -File .\run_esmini_batch.ps1

# 뷰어 창을 띄우고 실시간으로 1~5번만
powershell -ExecutionPolicy Bypass -File .\run_esmini_batch.ps1 -ShowWindow -Realtime -StartIndex 1 -EndIndex 5
```

결과는 `Projects/Cut-In-TestCases/results/summary/run_summary_<시각>.csv`, `run_report_<시각>.md` 로 실행할 때마다 새로 생성됩니다.
기대 결과는 동일하게 `PASS 40 / FAIL 10` 입니다.

### 8. 참고 / 문제 해결

- **스크립트 실행이 막힐 때**: `powershell -ExecutionPolicy Bypass -File ...` 형태로 실행하거나,
  현재 세션에서만 `Set-ExecutionPolicy -Scope Process Bypass` 를 먼저 실행합니다.
- **결과 덮어쓰기**: `run_all.ps1` 은 실행할 때마다 `results/` 의 기존 파일을 덮어씁니다. 이전 결과를 남기려면 실행 전 복사해 두세요.
  (`results/` 는 `.gitignore` 에 포함되어 커밋되지 않습니다.)
- **도로 파일**: 시나리오는 같은 폴더의 `Straight 2-lane Highway.xodr` 를 상대 경로로 참조합니다.
  로그에 `Loaded OpenDRIVE: Straight 2-lane Highway.xodr` 가 찍히면 정상입니다.
- **esmini 버전**: `esmini-demo_Windows/esmini-demo/version.txt` (v3.6.0). esmini 옵션 전체 목록은 `esmini.exe --help` 또는 `esmini-demo_Windows/esmini-demo/docs/` 참고.

---

## 라이선스

- 이 저장소의 시나리오·스크립트·문서: [MIT License](LICENSE)
- `esmini-demo_Windows/` : esmini 배포본 그대로이며 [Mozilla Public License 2.0](esmini-demo_Windows/esmini-demo/LICENSE) 을 따릅니다.
  포함된 서드파티 구성요소의 라이선스는 `esmini-demo_Windows/esmini-demo/3rd_party_terms_and_licenses/` 를 참고하세요.
- AVL Scenario Designer 는 AVL List GmbH 의 상용 소프트웨어이며 이 저장소에 포함되어 있지 않습니다.
