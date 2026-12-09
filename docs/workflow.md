# workflow

## 開新對話
先讀 `PLAN.md`，再讀它指定的 `specs/NN-*.md`。只做該 spec 的範圍，「這一步不做」的項目不要動。

## 外圈（每一步）
1. 寫 `specs/NN-名稱.md`：驗收條件、時間上限、「這一步不做」、每個風險的所有候選方法
2. 跑內圈，把每一小項做完
3. 照驗收條件判斷：
   - 達成（全部打勾）→ 整理，再進下一步
   - 部分達成 → 再試一輪，或寫進 spec 的「已知限制」先往下走
   - 做不到 → 停止寫程式、不自己換技術，回聊天討論
4. 結果寫進 `PLAN.md`

**整理**：AI 列出重複程式、沒用到的套件和檔案，使用者同意才刪；重複的坑從 `ai-incidents.md` 升級成 `CLAUDE.md` 規則。

## 內圈（每一小項）
1. 開始：讀 `PLAN.md`，白話說要做哪一項
2. 探索：讀相關檔案，說明現況，先不改
3. 計劃：Plan Mode；不清楚的一次問一題
4. 先寫測試，確認會失敗
5. 執行：一次一小步
6. 驗證：貼出 `flutter analyze`、`flutter test`、`ffprobe` 輸出
7. 審查：只看不改
8. 理解：白話解釋改了什麼、為什麼
9. 結束：更新 `PLAN.md`，給 commit 訊息

有多種做法要實驗時：全部列進 spec，照順序全部試完再比較。
需求改了：`specs/product.md` → `specs/roadmap.md` 和 `specs/NN` → 程式。

## git
- 每個步驟（或實驗／小項），AI 先從 `master` 開分支 `類型/NN-簡短英文`（例：`feat/01-skeleton`）。工作區不乾淨就先停下來問。
- AI 不 `git add`、不 commit、不 merge、不 push；只給 conventional commit 訊息（例：`feat: 加入錄影頁面`），並列出改了哪些檔案。
- 刪檔用 `rm`，不用 `git rm`（會把刪除放進暫存區）；不小心放進去就 `git reset -q -- <檔案>` 退回。
- 使用者自己看差異、commit、merge。

## 每個 .md 的唯一工作
| 檔案 | 唯一工作 | 何時讀 |
|---|---|---|
| `CLAUDE.md` | AI 怎麼合作、寫程式規則 | 自動載入 |
| `docs/workflow.md` | 工作流程、各檔案分工 | 自動載入 |
| `PLAN.md` | 進度：現在、待做、已完成 | 每次開頭 |
| `ai-incidents.md` | 踩坑：問題 → 解法 | 遇到問題、整理時 |
| `specs/product.md` | 產品做什麼、為什麼 | 需要時讀相關段落 |
| `specs/roadmap.md` | 步驟順序、依賴、風險 | 開始新步驟 |
| `specs/NN-*.md` | 單一步驟的驗收條件與做法 | 做該步驟時 |
| `docs/tech-decisions.md` | 採用的技術、決定紀錄、已知限制 | 自動載入 |
| `docs/product-decisions.md` | 產品決定的問答紀錄 | 要查由來時 |
| `docs/device-testing.md` | 手機裝機指令、測試影片 | 裝機前 |
| `docs/archive/` | 做完的舊紀錄（不再更新） | 要查舊數據時 |

一類資訊只寫在一個檔案，其他地方只放指向它的連結。
