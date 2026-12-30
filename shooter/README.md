# 水豚槍戰 Godot 原型

Godot 4.8 原生版原型，跟網頁版《水豚槍戰》同風格：彩色主大廳、紅藍決鬥墊、
穿隊服的水豚、溫泉競技場。全部 Godot 原生低面數模型，原創素材。

## 安裝（Arch Linux / Manjaro x86_64）

```bash
sudo pacman -U shui-tun-qiang-zhan-godot-0.1.0-1-x86_64.pkg.tar.zst
```

裝好後從應用程式選單開「水豚槍戰（Godot）」，或執行：

```bash
shui-tun-qiang-zhan-godot
```

## OpenGL（ATC-220 建議）

預設使用 **Compatibility renderer（OpenGL）**，不要用 Vulkan/Forward+。
啟動器也固定帶 `--rendering-driver opengl3`。ATC-220 跑 OpenGL 比較順，
效能模式預設關陰影、3D 解析度縮放 75%。

- `F2`：解析度縮放 60% / 75% / 100%
- `F3`：陰影開（低）/ 關（效能）
- 左上角顯示 FPS

## 玩法

- 主大廳：WASD + 滑鼠走動，北邊決鬥墊按 `E` 開始 1v1 AI，
  中央訓練場按 `E` 進入；武器庫 / 排行榜 / 帳號中心 / 私人伺服器先展示與提示
- 訓練場：射擊水豚靶子得分
- 1v1 AI：先拿 5 回合。AI 會移動、橫移、避障、跳躍、裝彈；
  不能直接往後射、不能瞬間 180 鎖定，要轉身面向你、有視線才開火
- `1/2/3` 切換突擊步槍 / 手槍 / 近戰球棒，`R` 裝彈，`Space` 跳，
  `Shift` 快跑，`L` 回大廳，`Esc` 放開滑鼠

## 網頁版連動（規劃中，尚未連線）

網頁版保留。未來兩邊共用同一台 **Go + WebSocket** 伺服器：
帳號、鑰匙、解鎖、排行榜走 HTTPS API，房間與對戰走 WebSocket，
Godot 玩家與網頁玩家可同房。設定預留在 `project/scripts/net_config.gd`，
原型目前是離線 AI，不要當成已連動。

## 專案結構

- `project/` Godot 4.8 專案（`scripts/main.gd` 玩法與建模、`scripts/net_config.gd` 連動設定）
- `build/` 匯出的 Linux x86_64 執行檔
- `tools/` 官方 Godot 4.8-stable 編輯器與 export templates（建置用）

## iPhone 版（GitHub Actions 編譯未簽名 IPA + 巨魔商店測試）

程式碼公開放在既有公開儲存庫 `Jim0325290/Hi`：根目錄 `index.html` 不動，
Godot 專案在 `shooter/` 子資料夾，workflow 在儲存庫根目錄
`.github/workflows/ios-ipa.yml`（路徑對應 `shooter/project`）。

iPhone 版是橫向觸控：左搖桿移動、右側拖曳瞄準，開火 / 跳 / 裝彈 /
換武器 / 互動按鈕。官方自瞄只有手機觸控（輕微吸附減速、不隔牆、
不鎖頭，可開關），自動射擊可開關且有反應延遲。電腦版 WASD + 滑鼠，
完全沒有自瞄。最低 iOS 14.0，bundle id `com.twcapy.shuitunqiangzhan`，
給 iPhone 6s Plus（iOS 15.8）用 TrollStore（巨魔商店）測試。

編譯步驟（GitHub 網頁操作，不用 Mac、不用 Apple 開發者帳號）：

1. 打開儲存庫的 Actions 分頁
2. 左邊選「Build unsigned iOS IPA (TrollStore test)」
3. 按「Run workflow」
4. 等跑完，點進那次執行
5. 在 Artifacts 下載 `shui-tun-qiang-zhan-unsigned-ipa`
6. 解壓後得到 `shui-tun-qiang-zhan-unsigned.ipa`

安裝步驟（iPhone 6s Plus）：

1. 把 IPA 傳到手機（AirDrop / 檔案 App / 雲端硬碟都可以）
2. 用 TrollStore 開啟這個 IPA
3. 按 Install 安裝
4. 回主畫面打開「水豚槍戰」

注意：這是未簽名測試包，只能用巨魔商店裝，不能上 App Store。
本地 Linux 只能匯出 Xcode 專案，IPA 本體要靠 GitHub 的 macOS runner 編譯。
