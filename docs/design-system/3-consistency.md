# 정리할 곳

지금 코드에서 이 시스템을 벗어난 부분입니다(main@fe43ee7에서 조사, 이후 고친 내용은 각 절에 적음). 새 화면에서는 이 패턴을 따라 하지 않고, 기존 코드는 항목마다 연결된 GitHub 이슈에서 하나씩 맞춥니다. 숫자는 `Sources/`에서 센 사용 횟수입니다.

## 1. 공통 토큰 파일 — 일부 완료 (#623)

공통 모듈 `Packages/QuillDesignTokens`(#623)에 간격·반경, 경고·오류 색, 노트 툴바가 쓰는 색·그림자·크기를 두었습니다. 나머지 색·그림자와 기존 화면의 숫자는 아래 이슈들에서 옮깁니다.

색·간격·반경이 모두 각 뷰에 숫자로 직접 들어 있습니다(`spacing:` 값 18종, `cornerRadius:` 13종, 그림자 8종). iPhone·iPad와 같이 쓰려면 Swift 패키지(예: `QuillDesign`)에 `QuillColor`, `QuillSpacing`, `QuillRadius`, `QuillFont`를 두고 macOS·iOS가 함께 가져다 쓰는 구조를 권장합니다. 이미 있는 `QuillMotion`, `QuillContrast`, `QuillTransparency`(AccessibilityDisplayPreferences.swift)가 좋은 출발점입니다.

## 2. 강조색 대신 파랑을 직접 씀 (#624)

- `Color.blue` 22곳, `.foregroundStyle(.blue)` 11곳(SettingsView 19, NoteBrowserView 5, ShortcutComponents 5, MenuBarView 4).
- 사용자가 시스템 강조색을 바꾸면 이 부분만 파랗게 남습니다. 모두 `accent`(`Color.accentColor`)로.

## 3. 선택 카드 모양이 네 가지 (#625)

| 위치 | 바탕 | 테두리 | 반경 | 안쪽 여백 |
| --- | --- | --- | --- | --- |
| `OverlayLayoutOptionRow` | `surface-control` | 파랑 2pt | 8 | 14 |
| 모델 행(`ModelRowView` 등) | `accent-tint-selected` | `accent-stroke-selected` 1pt | 6 | 8 |
| `ShortcutComponents`, `MicrophoneOptionRow` | 파랑 10% | 파랑 1.5pt | 8 | 12 |
| 온보딩 선택 카드 | `accent-tint-selected` | — | — | — |

→ 하나로: 가장 많이 쓰는 모양(`accent` 10% + `accent` 1.5pt, `radius-8`, 여백 `space-12`)에 맞추고 `Color.blue` 대신 `accent`(컴포넌트 **OptionRow** 참고).

**정리함(#625):** `Sources/OptionRow.swift`의 `OptionRowLabel` 하나로 그립니다. 왼쪽 `checkmark.circle.fill`/`circle`, 선택되면 `accent` 10% 바탕과 `accent` 1.5pt 테두리, `radius-8`, 여백 `space-12`(설명 줄이 있으면 `space-14`). 오디오 소스·마이크, 단축키 프리셋과 직접 녹음한 단축키, 오버레이 배치, 파형 표시가 씁니다. VoiceOver는 `optionRowAccessibility`로 한 요소와 선택 상태를 읽습니다. 온보딩의 처리 위치 카드(큰 기호가 있는 나란한 타일)와 모델 행(설치 상태와 버튼까지 보여 줌)은 다른 일을 하므로 따로 둡니다.

## 4. 경고 노랑이 두 가지 (#626)

- 배너·이슈: `issue-warning`(밝은 화면 #c47318, 어두운 화면 #f2b35c, #736 Q2). QuillUserIssueView.swift에 두 번 적혀 있던 리터럴은 `QuillColor.issueWarning` 하나로 합쳤습니다.
- 설정 안 주의 문구: 아직 시스템 `.orange`·`.green` 리터럴입니다. `status-processing`·`status-done`은 #736 Q2부터 밝은 화면에서 더 진하므로(#B95000·#1F7A36), 설정 화면을 토큰으로 옮기면 밝은 화면 색이 바뀝니다(후속).
→ 경고 의미는 `issue-warning` 하나로, `.orange`는 처리 중 상태에만.

## 5. 단계 밖의 값 (#627)

- 반경 7(입력 선택 버튼, 노트 내보내기 2곳), 5(18pt 앱 아이콘), 14(권한 안내 창), 1·1.5(막대) → 7은 `radius-6` 또는 `radius-8`, 14는 `radius-10` 또는 `radius-18`로.
- 간격 5, 7, 9, 18, 22, 2.5 → 가까운 단계로. 단, 파형 막대 간격 2.5와 노트 행 세로 9는 의도된 값이라 유지.
- 글자 11.5(행 미리보기, 취소 버튼), 10.5(회의 알림 시작 시각) → 반 단위 크기는 역할 토큰(`row-preview`, `reminder-meta`)으로만 허용하고 새로 만들지 않습니다.

## 6. 그 밖 (#628)

- `YellowSpinner`는 이름과 달리 주황(`status-processing`)으로만 쓰임 → `ProcessingSpinner`로 이름 정리.
- `SettingsCard`는 `.cornerRadius(10)` + 별도 테두리, 다른 카드는 `background(_, in: shape)` → 한 가지 방식으로.
- 라이트/다크 차이를 `colorScheme == .dark ? white : primary`로 매번 분기 → `fill-*`, `stroke-*` 토큰 하나로 감싸기.
- `label-tertiary` 글자는 대비 4.5:1 미달. 빈 상태 장식 외에 설명 문구로 쓰인 곳은 `label-secondary`로.
- `issue-warning`은 밝은 화면에서 진한 #C47318(3:1 이상), 어두운 화면에서 #F2B35C를 두 앱 모두 씁니다(#736 Q2). `issue-error`는 아직 밝은 바탕에서 3:1 미달이라 아이콘 전용입니다.

## 7. 설정 페이지 머리가 탭마다 다름 (#629)

캘린더, iCloud 동기화, AI 도구, 기록 복구 탭에는 큰 페이지 제목이 있고, 일반·모양·모델·프롬프트·단축키·입력에는 없습니다. 정보 탭은 앱 아이콘 머리를 씁니다. → 모두 없애거나 모두 두는 쪽으로 하나로.

**정리함(#629):** 큰 제목을 모두 없앴습니다. 사이드바가 이미 페이지 이름을 보여 주고, 설정 창은 노트 창처럼 제목줄 글자를 숨기므로 모든 페이지가 첫 카드부터 시작합니다. 정보 탭의 앱 아이콘 머리는 페이지 제목이 아니라 내용이라 그대로 둡니다.

## 8. 번역되지 않은 문구 (#630)

한국어 화면에 영어가 남아 있습니다: 모양 탭 카드 제목 "Recording Overlay", 단축키 탭의 "Hold to Talk", "Tap to Toggle", "Paste Again", "Disabled", "Custom Shortcut", "Record any key combo.", "Record…". 개발 빌드에서는 "Quill Dev이(가)"처럼 조사가 어색하게 붙는 문구도 있습니다.

해결함: 위 문구는 한국어로 보이고, 앱 이름 바로 뒤에 조사를 붙이지 않도록 문장을 바꿨습니다. 단축키 이름 뒤의 "을(를)"은 아직 남아 있습니다.

## 9. 켜기/끄기 컨트롤이 섞여 있음 (#631)

같은 성격의 켜기/끄기가 체크박스와 스위치로 섞여 있습니다(화면 구성 › 설정 창의 규칙 참고). 카드 머리 스위치, 줄 안 스위치, 체크박스의 쓰임을 지금 규칙대로 유지하되, 새 설정은 이 규칙에 맞춥니다.

**정리함(#631):** 설정의 `Toggle`을 모두 대조했습니다. 기능 전체를 켜는데 체크박스였던 받아쓰기 중 오디오·편집 모드·회의 녹음 알림을 스위치로 바꿨습니다. 저장 공간 최적화는 카드 안 옵션이지만 동기화 스위치 아래 두 줄짜리 행이고 iPhone과 같은 모양이라 스위치로 두고 이유를 주석으로 남겼습니다. 규칙은 `SettingsCard` 주석에 적었고, 테스트가 파일별 스위치 수와 기능 토글이 스위치인지를 지킵니다. **#994:** 카드 안 옵션도 체크박스 대신 작은 스위치로 바꾸고, 모든 스위치를 카드 오른쪽 끝에 맞췄습니다. 요약의 할 일은 두 앱이 함께 쓰는 동그란 체크(`NoteSummaryCheck`)이고, 캘린더 목록과 파일로 저장은 노트 다중 선택의 체크를 씁니다.

## 10. iPhone 앱(`quill-universal`)이 벗어난 곳

`quill-universal` main@b8a32b02의 `ApplePlatforms/QuillMobile/QuilliOS/`에서 조사했습니다. 맞추는 작업은 그 저장소에서 합니다.

- **강조색이 고정 hex.** `QuillVisualSystem`의 `accent`가 `#007AFF` / `#0A84FF`로 고정이고 `.tint(...)`로 직접 겁니다. 시스템 강조색을 바꿔도 따라가지 않습니다(원칙 1). 다른 역할도 시스템 의미 색 대신 hex 팔레트라, 대비 높이기에서 시스템이 진하게 바꿔 주는 처리를 받지 못합니다.
- **오류 색 규칙이 반대.** 배너의 오류 아이콘(`exclamationmark.circle`)은 회색이고, 설정 화면의 오류 문구는 글자를 빨갛게 칠합니다(클라우드 공급자 설정 등 8곳). → 오류는 아이콘만 `issue-error` 계열로, 글자는 `label-secondary`로.
- **경고 노랑.** iPhone `QuillStatusBanner.warningTint`는 공통 `QuillColor.issueWarning`을 씁니다(#744). #736 Q2부터 이 토큰이 밝은 화면 #C47318, 어두운 화면 #F2B35C라 두 앱이 같습니다(iPhone은 고정 버전을 옮길 때 반영).
- **단계 밖 값.** 간격·여백 리터럴 1, 2, 3, 5, 6, 7, 10과 반경 리터럴 5, 6, 8, 9, 10이 `Spacing`·`Radius` 밖에 있습니다. `Radius`에는 10·16·20만 있어 배너 9, 녹음 막대 30이 이름 없이 쓰입니다.
- **움직임 값이 macOS와 다름.** 제자리 컨트롤 0.18 easeOut(macOS 0.12 easeInOut), 누름 0.97배(macOS 0.92배), 동작 줄이기에서도 0.15초 애니메이션이 남습니다(macOS는 없음). `QuillMotion`을 거치지 않는 애니메이션이 3곳(온보딩, Mac 노트 상세, 요약 탭) 있습니다.
- **색 구분 없이 보기가 한 곳뿐.** 노트 행의 실패 표시만 모양을 바꿉니다. 녹음 막대의 주의 상태 등은 확인이 필요합니다.
- **녹음 표면.** 짙은 회색에 파형 없는 녹음 막대는 원칙 2(검정 위 흰 파형)와 다릅니다. 지금은 그대로 두기로 했습니다(**iPhone · iPad › 결정할 것** 4번, 보류). 녹음 버튼 56pt는 플랫폼별 크기로 확정해 더는 벗어난 곳이 아닙니다.
- **토큰 공유 진행 중.** 공통 노트 툴바는 `Packages/QuillDesignTokens`를 쓰지만, iOS의 다른 화면은 아직 자체 `QuillVisualSystem`을 둡니다. #697에서 옮길 때 `Spacing.xs`→`space8`처럼 이름을 맞춥니다.
- **남은 주석.** 노트 목록 코드(`CaptureLibraryView.swift`)에 지금 동작과 맞지 않는 "취소 토스트" 주석이 남아 있습니다.
