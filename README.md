# Fire卡啦Ok for iPhone（StemKaraoke iOS）

用自己的歌唱 KTV：分出人聲和伴奏，原唱／伴唱一鍵切換，畫面放逐字變色的字幕和會跟著節拍動的背景，也可以投到電視。
和 Android 版 [ai-stemd-karaoke](https://github.com/znikang/ai-stemd-karaoke) 同一套做法，播放引擎、分離、歌詞對時間的 C++ 和 [StemDJ](https://github.com/znikang/ai-stemdj) 共用。

## 功能

- 曲庫：從「檔案」一次加好幾首（MP3、M4A、WAV…），加進來就排隊分離人聲；搜尋、改歌名、刪除
- 歌單：點歌（沒在唱就馬上開始）、插播、上移、移除；唱完自動下一首
- 分人聲／伴奏：iPhone 上 htdemucs（ONNX Runtime + Core ML），或交給配對的 StemDJ for Mac（快、乾淨）；分好之前先放原曲，分好自動換成兩軌
- 原唱／伴唱（淡入淡出）、導唱音量、升降 Key ±6（每首記住）、速度 80–120%（不變調）
- KTV 字幕：上下兩行交替、逐字變色、開唱前倒數點、前奏／間奏秒數；字幕大小和顏色可調
- 歌詞：**不上網找**（準備上架 App Store）。iPhone 用 SenseVoice 聽人聲寫出歌詞，或貼上歌詞讓它對時間；Mac 分的歌用 Mac 找好、對好的歌詞。校時：早／晚 0.5 秒、點一行跳過去、長按一行＝這行從現在開始
- 音準評分：iPhone 麥克風聽房間裡的歌聲，比對原唱音高（伴唱時評分），音高軌道、每句跳分數、唱完結算、每首最高分
- 背景：輪播、漸層流動、粒子、星空、火焰（跟著節拍跳）、小動物
- 接電視：AirPlay 螢幕鏡像（或 HDMI 轉接頭）時，電視全螢幕放字幕和背景，iPhone 變遙控器
- 鎖定畫面／耳機：播放暫停；「下一首」鍵＝原唱／伴唱，「上一首」＝從頭

## Build

```
scripts/build_local.sh          # 編好裝到接著的 iPhone（第一次會下載 ONNX Runtime、Eigen）
scripts/build_local.sh --open   # 用 Xcode 開
```

加檔案或刪檔案之後跑 `python3 scripts/gen_xcodeproj.py` 重新產生專案檔。
GitHub Actions 的「iOS build check」可以手動跑，在雲端的 Mac 上編譯檢查（不簽章、不安裝）。

## 共用的程式

`Karaoke/Engine/Core/`（播放引擎、分離、拍點）從 ai-stemdj 的 `Core/` 複製：`scripts/sync_core.sh ../ai-stemdj`。
`sensevoice.*`、`Lyrics/LyricsCore.swift`（對時間）和 StemDJ iOS 版相同。
