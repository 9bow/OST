import OSTCore

enum AppCopy {
    static func text(_ english: String, language: AppDisplayLanguage) -> String {
        switch language {
        case .english:
            return english
        case .chinese:
            return chinese[english] ?? english
        case .japanese:
            return japanese[english] ?? english
        case .korean:
            return korean[english] ?? english
        }
    }

    static func languageName(_ language: SupportedLanguage, displayLanguage: AppDisplayLanguage) -> String {
        let key: String
        switch language {
        case .english: key = "English"
        case .chineseSimplified: key = "Chinese (Simplified)"
        case .chineseTraditional: key = "Chinese (Traditional)"
        case .japanese: key = "Japanese"
        case .korean: key = "Korean"
        }
        return text(key, language: displayLanguage)
    }

    static func productLanguageName(_ language: SupportedLanguage, displayLanguage: AppDisplayLanguage) -> String {
        language.isChinese ? text("Chinese", language: displayLanguage)
            : languageName(language, displayLanguage: displayLanguage)
    }

    static func captureFailure(_ failure: CaptureFailure, language: AppDisplayLanguage) -> String {
        switch failure {
        case .permissionDenied: return text("System audio permission was denied.", language: language)
        case .permissionRevoked: return text("System audio permission was revoked.", language: language)
        case .microphonePermissionDenied: return text("Microphone permission was denied or revoked.", language: language)
        case .microphoneUnavailable: return text("No microphone is available.", language: language)
        case .microphoneCaptureFailed: return text("Microphone capture failed.", language: language)
        case .outputDeviceUnavailable: return text("No audio output device is available.", language: language)
        case .unsupportedLanguage(let value):
            return text("This language is not supported:", language: language) + " " + languageName(value, displayLanguage: language)
        case .speechLanguagePackUnavailable(let value):
            return text("The transcription language pack is unavailable:", language: language) + " " + languageName(value, displayLanguage: language)
        case .translationLanguagePackUnavailable: return text("The translation language pack is not installed.", language: language)
        case .automaticModelMissing: return text("Download an MLX model to use automatic language detection.", language: language)
        case .unsupportedDetectedLanguage: return text("The detected language is outside the supported set.", language: language)
        case .silentInput: return text("No audible input was detected.", language: language)
        case .inferenceOverload: return text("Transcription is falling behind real time.", language: language)
        case .modelLoadFailed: return text("The selected local model could not be loaded.", language: language)
        case .audioSystem(let reason): return text("Audio system error:", language: language) + " " + reason
        }
    }

    private static let chinese: [String: String] = [
        "Version": "版本",
        "Microphone": "麦克风",
        "Microphone input": "麦克风输入",
        "Off": "关闭",
        "Speaker diarization": "说话人区分",
        "Speaker": "说话人",
        "Sortformer labels up to four speakers per input. Numbers are independent. Restart capture after changes.": "Sortformer 为每个输入分别标记最多四位说话人。更改后请重新开始捕获。",
        "Enable microphone input separately to label its speakers.": "要区分麦克风中的说话人，请单独启用麦克风输入。",
        "Install Sortformer in Models and restart capture.": "请在模型中安装 Sortformer 并重新开始捕获。",
        "Speaker labels unavailable. Transcription continues.": "说话人区分不可用。转写继续。",
        "Low memory. Speaker labels paused until restart.": "内存不足。说话人区分已暂停，直到重新开始捕获。",
        "Quiet audio boost": "小音量增强",
        "Apply to": "应用于",
        "Microphone only": "仅麦克风",
        "System audio only": "仅系统音频",
        "Both": "两者",
        "Boosts quiet sounds for transcription only. Background noise may also increase. Restart capture after changes.": "仅在转写时增强较小的声音。背景噪声也可能被放大。更改后请重新开始捕获。",
        "Transcribe only": "仅转写",
        "Transcribe and translate": "转写并翻译",
        "System audio stays enabled. Microphone input uses the selected input language and providers. Restart capture after changes.": "系统音频保持启用。麦克风输入使用所选输入语言和提供方。修改后请重新开始捕获。",
        "Capturing both inputs uses more memory and processing time. Use headphones to avoid transcribing speaker audio twice.": "同时捕获两种输入会占用更多内存和处理时间。请使用耳机，避免重复转写扬声器的声音。",
        "Microphone subtitles": "麦克风字幕",
        "Microphone transcripts, translations, and live previews use this color and a microphone symbol.": "麦克风转写、翻译和实时预览使用此颜色，并带有麦克风图标。",
        "Microphone subtitles appear here.": "麦克风字幕将显示在这里。",
        "Open Microphone Permission Settings": "打开麦克风权限设置",
        "Microphone permission was denied or revoked.": "麦克风权限被拒绝或撤销。",
        "No microphone is available.": "没有可用的麦克风。",
        "Microphone capture failed.": "麦克风捕获失败。",
        "Keyword boosting": "关键词优先识别",
        "Preferred transcription terms": "优先识别的转写术语",
        "Enter one short term per line, such as PyTorch or a product name. The first 100 unique terms are used.": "每行输入一个简短术语，例如 PyTorch 或产品名称。仅使用前 100 个不重复的术语。",
        "Qwen3 ASR uses these hints for confirmed transcripts, not live previews. Recognition is not guaranteed. Restart capture after changes.": "Qwen3 ASR 在生成确认的转写结果时参考这些术语，实时预览不受影响。无法保证识别结果。修改后请重新开始捕获。",
        "Apple Speech does not use these terms. Select Qwen3 ASR to enable keyword boosting.": "Apple Speech 不使用这些术语。请选择 Qwen3 ASR 以启用关键词优先识别。",
        "Displayed subtitles": "显示字幕", "Transcript and translation": "原文和翻译", "Transcript only": "仅原文", "Translation only": "仅翻译",
        "Save Subtitles": "保存字幕",
        "Turning this off stops saving immediately. Enabling it or changing folders takes effect on the next capture.": "关闭后立即停止保存。开启或更改文件夹将在下次捕获时生效。",
        "Save up to 1,000 confirmed subtitles from the overlay. Live previews are excluded.": "最多保存悬浮字幕中的 1,000 条已确认字幕, 不含实时预览。",
        "Could not save subtitles.": "无法保存字幕。",
        "Choose a writable location and a file that is not being used for session recording.": "请选择可写入的位置, 避免使用正在记录会话的文件。",
        "Clear Subtitles": "清空字幕",
        "Clear subtitles from the overlay?": "清空悬浮窗口中的字幕?",
        "Unsaved subtitles will be lost. Capture and session files are unaffected.": "未保存的字幕将丢失。录制和会话文件不受影响。",
        "General": "通用", "Models": "模型", "Appearance": "外观", "Overlay": "悬浮字幕", "Privacy": "隐私",
        "Close": "关闭", "Cancel": "取消", "Start": "开始", "Stop": "停止", "Quit": "退出", "Settings…": "设置…",
        "App language": "应用语言", "English": "英语", "Chinese": "中文", "Chinese (Simplified)": "中文（简体）", "Chinese (Traditional)": "中文（繁体）", "Japanese": "日语", "Korean": "韩语",
        "Input language": "输入语言", "Target language": "目标语言", "Chinese script": "中文字体", "Simplified": "简体", "Traditional": "繁体", "Automatic detection (MLX ASR)": "自动检测（MLX ASR）",
        "Switch between English, Chinese, Japanese, and Korean. Confirmed phrases are translated into the target language. Restart capture after changes.": "可在英语、中文、日语和韩语之间切换。确认后的语句会翻译为目标语言。更改后请重新开始录制。",
        "Endpoint detection (EPD)": "语句结束检测（EPD）", "Silence interval": "静音间隔", "Transcription provider": "转写提供方", "Translation provider": "翻译提供方", "Experimental": "实验性",
        "License": "许可证",
        "Download size": "下载大小",
        "Queued": "排队中",
        "Checking disk space": "正在检查磁盘空间",
        "Downloading": "正在下载",
        "Verifying files": "正在验证文件",
        "Installing": "正在安装",
        "Installed": "已安装",
        "Download cancelled": "下载已取消",
        "Download failed": "下载失败",
        "The model download service is unavailable.": "模型下载服务不可用。",
        "The model download could not be started.": "无法开始下载模型。",
        "The model download could not be cancelled.": "无法取消模型下载。",
        "The downloaded model could not be deleted.": "无法删除已下载的模型。",
        "Available models": "可用模型", "Download": "下载", "Resume": "继续", "Show in Finder": "在访达中显示", "Delete Downloaded Model": "删除已下载模型", "View license": "查看许可证", "Copyright and notices": "版权与声明",
        "Source transcript": "原文", "Confirmed translation": "已确认翻译", "Current translation preview": "当前翻译预览", "Text size": "文字大小", "Text color": "文字颜色", "Background": "背景", "Background color": "背景颜色", "Opacity": "不透明度",
        "Layout": "布局", "Window arrangement": "窗口布局", "Combined window": "合并窗口", "Separate transcript and translation": "分离原文与翻译", "Text alignment": "文字对齐", "Left": "左", "Center": "居中", "Right": "右", "Confirmed lines per area": "每个区域的已确认行数", "Window controls": "窗口控制", "Lock window and pass clicks through": "锁定窗口并穿透点击", "Reset overlay position and size": "重置悬浮字幕位置和大小", "Overlay window preview": "悬浮字幕窗口预览", "Transcript window": "原文窗口", "Translation window": "翻译窗口",
        "Permission": "权限", "Open System Audio Permission Settings": "打开系统音频权限设置", "Session files": "会话文件", "Save each session to text files": "将每个会话保存为文本文件", "Choose Folder…": "选择文件夹…", "Data stays on this Mac": "数据仅保留在此 Mac 上", "Allowed": "已允许", "Denied or revoked": "已拒绝或撤销", "Checked when capture starts": "开始录制时检查",
        "Waiting": "等待中", "Checking permission": "正在检查权限", "Preparing models": "正在准备模型", "Capturing": "正在录制", "Stopping": "正在停止", "Stopped": "已停止", "Detected:": "检测到：", "Show Overlay": "显示悬浮字幕", "Hide Overlay": "隐藏悬浮字幕", "Lock Overlay": "锁定悬浮字幕", "Unlock Overlay": "解锁悬浮字幕", "Restart Capture": "重新开始录制", "Memory pressure — using Apple Translation": "内存压力较大 — 正在使用 Apple Translation",
        "Session file recording stopped because a write failed.": "写入失败，会话文件已停止记录。",
        "Choose a folder for session files": "选择会话文件夹", "Choose": "选择", "The selected folder could not be saved.": "无法保存所选文件夹。", "Session files could not be created in the selected folder.": "无法在所选文件夹中创建会话文件。",
        "System audio permission was denied.": "系统音频权限被拒绝。", "System audio permission was revoked.": "系统音频权限已撤销。", "No audio output device is available.": "没有可用的音频输出设备。", "The selected local model could not be loaded.": "无法载入所选本地模型。",
        "Download Model": "下载模型", "Agree to License and Download": "同意许可证并下载", "The model can be downloaded again later.": "以后可以重新下载此模型。", "Changes to the app language are applied immediately.": "应用语言更改会立即生效。", "%.1f sec": "%.1f 秒",
        "A pause stabilizes the current segment for translation. A short pause does not force a new visible line. Restart capture after changing this value.": "达到此静音时间后，当前片段会稳定并进行翻译。短暂停顿不会强制换行。更改后请重新开始录制。",
        "Provider and model changes apply when the next capture starts.": "提供方和模型更改将在下次开始录制时生效。", "MLX translation prompt": "MLX 翻译提示词", "Restore Default Prompt": "恢复默认提示词", "High memory": "高内存", "MLX ASR model": "MLX ASR 模型", "MLX translation model": "MLX 翻译模型",
        "{source_language} and {target_language} are replaced with the selected language names. Leave this empty to use the default prompt. Changes apply to the next translation.": "{source_language} 和 {target_language} 会替换为所选语言名称。留空则使用默认提示词。更改将在下一次翻译时生效。",
        "Applies to confirmed transcript history and the two-line current transcription preview below it.": "适用于已确认的转写历史及其下方两行当前转写预览。", "Applies to translations added to history after a segment is confirmed.": "适用于片段确认后添加到历史记录的翻译。", "Shows the latest unconfirmed translation in two reserved lines below confirmed history. New text replaces the previous preview without hiding confirmed results.": "在已确认历史下方预留的两行中显示最新的未确认翻译。新文本会替换先前的预览，但不会遮挡已确认结果。",
        "Choose 2–10 confirmed lines for each transcript and translation area. Each area also reserves two preview lines, so the combined window can show up to 20 confirmed lines plus 4 preview lines.": "为每个原文和翻译区域选择 2–10 行已确认内容。每个区域还会预留两行预览，因此合并窗口最多可显示 20 行已确认内容和 4 行预览。", "Unlock the overlay to scroll through earlier results, resize it from an edge, or drag its background to move it.": "解锁悬浮字幕后，可滚动查看之前的结果、从边缘调整大小或拖动背景移动窗口。", "One or more text colors have low contrast against the background.": "一种或多种文字颜色与背景的对比度过低。",
        "Available disk space": "可用磁盘空间", "Estimated peak memory": "预计峰值内存", "Disk space is checked when the signed app runs.": "运行已签名应用时检查磁盘空间。", "Performance on base M1 has not been verified.": "尚未在基础款 M1 上验证性能。", "View runtime and model third-party notices": "查看运行时和模型第三方声明",
        "MLX translation model failed to load — using Apple Translation": "MLX 翻译模型加载失败 — 正在使用 Apple Translation", "MLX translation model unavailable — using Apple Translation": "MLX 翻译模型不可用 — 正在使用 Apple Translation", "Preparing translation language pack": "正在准备翻译语言包", "Translation provider setup failed": "翻译提供方设置失败", "Unsupported translation language pair": "不支持的翻译语言组合",
        "Audio system error:": "音频系统错误：", "Download an MLX model to use automatic language detection.": "请下载 MLX 模型以使用自动语言检测。", "No audible input was detected.": "未检测到可听见的输入。", "The detected language is outside the supported set.": "检测到的语言不在支持范围内。", "The transcription language pack is unavailable:": "转写语言包不可用：", "The translation language pack is not installed.": "尚未安装翻译语言包。", "This language is not supported:": "不支持此语言：", "Transcription is falling behind real time.": "转写速度跟不上实时音频。",
        "Processing delay": "处理延迟", "Reconfiguring audio output": "正在重新配置音频输出", "Silence": "静音", "Unsupported language": "不支持的语言", "Translation failed — showing transcript": "翻译失败 — 仅显示原文", "Translation pack setup failed — showing transcript": "翻译语言包设置失败 — 仅显示原文",
        "A session starts when capture starts and ends when capture stops. Confirmed transcripts and translations are saved as separate text files. This setting is off by default.": "会话从开始录制持续到停止录制。已确认的原文和翻译会分别保存为文本文件。此设置默认关闭。", "No folder selected": "未选择文件夹",
        "OST processes audio, transcripts, and translations on this Mac. The app has no feature that uploads or sends your audio, transcript, translation, settings, or saved session files outside your computer.": "OST 在这台 Mac 上处理音频、原文和翻译。应用没有任何将音频、原文、翻译、设置或保存的会话文件上传或发送到电脑外部的功能。", "Internet access is used only when you choose to download a model. OST receives model files and does not send your content.": "仅当你选择下载模型时才使用网络。OST 只接收模型文件，不会发送你的内容。", "When Apple Translation is used, macOS may send Apple non-content technical information such as the app identifier and selected language pair. Your audio, transcript, and translation text are not included.": "使用 Apple Translation 时，macOS 可能会向 Apple 发送不包含翻译内容的技术信息，例如应用标识符和所选语言组合。你的音频、转写文本和翻译文本不包含在其中。",
        "Transcription results appear here.": "转写结果将显示在这里。", "Confirmed translation results appear here.": "已确认的翻译将显示在这里。", "The current transcription preview appears here.": "当前转写预览将显示在这里。", "The current translation preview appears here.": "当前翻译预览将显示在这里。", "Choose Start from the OST menu bar icon.\nTranscription results appear here.": "从菜单栏的 OST 图标中选择“开始”。\n转写结果将显示在这里。", "Choose Start from the OST menu bar icon.\nTranslation results appear here.": "从菜单栏的 OST 图标中选择“开始”。\n翻译结果将显示在这里。",
        "This example follows the selected window arrangement, confirmed line count, alignment, text styles, background color, and opacity.": "此示例会跟随所选的窗口布局、已确认行数、对齐方式、文字样式、背景颜色和不透明度。",
        "lines": "行", "Preview": "预览", "The notice could not be loaded.": "无法载入声明。", "Checked when the signed app runs": "运行签名应用时检查"
    ]

    private static let japanese: [String: String] = [
        "Version": "バージョン",
        "Microphone": "マイク",
        "Microphone input": "マイク入力",
        "Off": "オフ",
        "Speaker diarization": "話者分離",
        "Speaker": "話者",
        "Sortformer labels up to four speakers per input. Numbers are independent. Restart capture after changes.": "Sortformer が入力ごとに最大4人の話者に個別の番号を付けます。変更後はキャプチャを再開してください。",
        "Enable microphone input separately to label its speakers.": "マイクの話者を区別するには、マイク入力を別途有効にしてください。",
        "Install Sortformer in Models and restart capture.": "モデルで Sortformer をインストールし、キャプチャを再開してください。",
        "Speaker labels unavailable. Transcription continues.": "話者分離を利用できません。文字起こしを続けます。",
        "Low memory. Speaker labels paused until restart.": "メモリ不足のため、キャプチャの再開まで話者分離を停止しました。",
        "Quiet audio boost": "小さな音の増幅",
        "Apply to": "適用先",
        "Microphone only": "マイクのみ",
        "System audio only": "システム音声のみ",
        "Both": "両方",
        "Boosts quiet sounds for transcription only. Background noise may also increase. Restart capture after changes.": "文字起こし用の小さな音を増幅します。背景ノイズも大きくなる場合があります。変更後はキャプチャを再開してください。",
        "Transcribe only": "文字起こしのみ",
        "Transcribe and translate": "文字起こしと翻訳",
        "System audio stays enabled. Microphone input uses the selected input language and providers. Restart capture after changes.": "システム音声は有効のままです。マイク入力には選択した入力言語とプロバイダを使用します。変更後はキャプチャを再開してください。",
        "Capturing both inputs uses more memory and processing time. Use headphones to avoid transcribing speaker audio twice.": "両方の入力をキャプチャすると、メモリ使用量と処理時間が増えます。スピーカーの音声を重複して文字起こししないよう、ヘッドフォンを使用してください。",
        "Microphone subtitles": "マイク字幕",
        "Microphone transcripts, translations, and live previews use this color and a microphone symbol.": "マイクの文字起こし、翻訳、リアルタイムプレビューには、この色とマイクのアイコンを使用します。",
        "Microphone subtitles appear here.": "マイクの字幕がここに表示されます。",
        "Open Microphone Permission Settings": "マイクの権限設定を開く",
        "Microphone permission was denied or revoked.": "マイクの権限が拒否または取り消されました。",
        "No microphone is available.": "利用可能なマイクがありません。",
        "Microphone capture failed.": "マイクのキャプチャに失敗しました。",
        "Keyword boosting": "キーワード優先認識",
        "Preferred transcription terms": "優先して認識する用語",
        "Enter one short term per line, such as PyTorch or a product name. The first 100 unique terms are used.": "PyTorch や製品名など、短い用語を1行に1つ入力してください。重複を除いた最初の100語を使用します。",
        "Qwen3 ASR uses these hints for confirmed transcripts, not live previews. Recognition is not guaranteed. Restart capture after changes.": "Qwen3 ASR は確定した文字起こしにこれらの用語を参考にします。リアルタイムのプレビューには反映されません。認識結果は保証されません。変更後はキャプチャを再開してください。",
        "Apple Speech does not use these terms. Select Qwen3 ASR to enable keyword boosting.": "Apple Speech ではこれらの用語を使用しません。キーワード優先認識を有効にするには Qwen3 ASR を選択してください。",
        "Displayed subtitles": "表示する字幕", "Transcript and translation": "原文と翻訳", "Transcript only": "原文のみ", "Translation only": "翻訳のみ",
        "Save Subtitles": "字幕を保存",
        "Turning this off stops saving immediately. Enabling it or changing folders takes effect on the next capture.": "オフにすると保存を直ちに停止します。オンへの切り替えやフォルダの変更は次のキャプチャから適用されます。",
        "Save up to 1,000 confirmed subtitles from the overlay. Live previews are excluded.": "オーバーレイの確定済み字幕を最大1,000件保存します。ライブプレビューは含まれません。",
        "Could not save subtitles.": "字幕を保存できませんでした。",
        "Choose a writable location and a file that is not being used for session recording.": "書き込み可能な場所で、セッションの記録に使用していないファイルを選択してください。",
        "Clear Subtitles": "字幕を消去",
        "Clear subtitles from the overlay?": "オーバーレイの字幕を消去しますか?",
        "Unsaved subtitles will be lost. Capture and session files are unaffected.": "未保存の字幕は失われます。キャプチャとセッションファイルには影響しません。",
        "General": "一般", "Models": "モデル", "Appearance": "外観", "Overlay": "オーバーレイ", "Privacy": "プライバシー",
        "Close": "閉じる", "Cancel": "キャンセル", "Start": "開始", "Stop": "停止", "Quit": "終了", "Settings…": "設定…",
        "App language": "表示言語", "English": "英語", "Chinese": "中国語", "Chinese (Simplified)": "中国語（簡体字）", "Chinese (Traditional)": "中国語（繁体字）", "Japanese": "日本語", "Korean": "韓国語",
        "Input language": "入力言語", "Target language": "翻訳先言語", "Chinese script": "中国語の表記", "Simplified": "簡体字", "Traditional": "繁体字", "Automatic detection (MLX ASR)": "自動検出（MLX ASR）",
        "Switch between English, Chinese, Japanese, and Korean. Confirmed phrases are translated into the target language. Restart capture after changes.": "英語、中国語、日本語、韓国語を切り替えて話せます。確定した発話を翻訳先の言語に翻訳します。変更後はキャプチャを再開してください。",
        "Endpoint detection (EPD)": "発話終了検出（EPD）", "Silence interval": "無音時間", "Transcription provider": "文字起こしプロバイダ", "Translation provider": "翻訳プロバイダ", "Experimental": "試験的",
        "License": "ライセンス",
        "Download size": "ダウンロードサイズ",
        "Queued": "待機中",
        "Checking disk space": "空き容量を確認中",
        "Downloading": "ダウンロード中",
        "Verifying files": "ファイルを検証中",
        "Installing": "インストール中",
        "Installed": "インストール済み",
        "Download cancelled": "ダウンロードをキャンセルしました",
        "Download failed": "ダウンロードに失敗しました",
        "The model download service is unavailable.": "モデルのダウンロードサービスを利用できません。",
        "The model download could not be started.": "モデルのダウンロードを開始できませんでした。",
        "The model download could not be cancelled.": "モデルのダウンロードをキャンセルできませんでした。",
        "The downloaded model could not be deleted.": "ダウンロードしたモデルを削除できませんでした。",
        "Available models": "利用可能なモデル", "Download": "ダウンロード", "Resume": "再開", "Show in Finder": "Finderで表示", "Delete Downloaded Model": "ダウンロード済みモデルを削除", "View license": "ライセンスを表示", "Copyright and notices": "著作権と通知",
        "Source transcript": "文字起こし", "Confirmed translation": "確定した翻訳", "Current translation preview": "現在の翻訳プレビュー", "Text size": "文字サイズ", "Text color": "文字色", "Background": "背景", "Background color": "背景色", "Opacity": "不透明度",
        "Layout": "配置", "Window arrangement": "ウインドウ構成", "Combined window": "1つのウインドウ", "Separate transcript and translation": "原文と翻訳を分離", "Text alignment": "文字揃え", "Left": "左", "Center": "中央", "Right": "右", "Confirmed lines per area": "各領域の確定行数", "Window controls": "ウインドウ操作", "Lock window and pass clicks through": "ウインドウを固定してクリックを透過", "Reset overlay position and size": "位置とサイズをリセット", "Overlay window preview": "オーバーレイウインドウのプレビュー", "Transcript window": "文字起こしウインドウ", "Translation window": "翻訳ウインドウ",
        "Permission": "権限", "Open System Audio Permission Settings": "システムオーディオ権限設定を開く", "Session files": "セッションファイル", "Save each session to text files": "セッションごとにテキストファイルへ保存", "Choose Folder…": "フォルダを選択…", "Data stays on this Mac": "データはこのMac内に保持されます", "Allowed": "許可済み", "Denied or revoked": "拒否または取り消し済み", "Checked when capture starts": "キャプチャ開始時に確認",
        "Waiting": "待機中", "Checking permission": "権限を確認中", "Preparing models": "モデルを準備中", "Capturing": "キャプチャ中", "Stopping": "停止中", "Stopped": "停止しました", "Detected:": "検出：", "Show Overlay": "オーバーレイを表示", "Hide Overlay": "オーバーレイを隠す", "Lock Overlay": "オーバーレイを固定", "Unlock Overlay": "固定を解除", "Restart Capture": "キャプチャを再開", "Memory pressure — using Apple Translation": "メモリ負荷が高いためApple Translationを使用中",
        "Session file recording stopped because a write failed.": "書き込みに失敗したため、セッションファイルの記録を停止しました。",
        "Choose a folder for session files": "セッションファイルのフォルダを選択", "Choose": "選択", "The selected folder could not be saved.": "選択したフォルダを保存できませんでした。", "Session files could not be created in the selected folder.": "選択したフォルダにセッションファイルを作成できませんでした。",
        "System audio permission was denied.": "システムオーディオの権限が拒否されました。", "System audio permission was revoked.": "システムオーディオの権限が取り消されました。", "No audio output device is available.": "利用可能なオーディオ出力デバイスがありません。", "The selected local model could not be loaded.": "選択したローカルモデルを読み込めませんでした。",
        "Download Model": "モデルをダウンロード", "Agree to License and Download": "ライセンスに同意してダウンロード", "The model can be downloaded again later.": "モデルは後で再ダウンロードできます。", "Changes to the app language are applied immediately.": "表示言語の変更はすぐに反映されます。", "%.1f sec": "%.1f秒",
        "A pause stabilizes the current segment for translation. A short pause does not force a new visible line. Restart capture after changing this value.": "指定した無音時間で現在の区間を確定し翻訳します。短い間だけで強制改行はしません。変更後はキャプチャを再開してください。",
        "Provider and model changes apply when the next capture starts.": "プロバイダとモデルの変更は次回のキャプチャ開始時に反映されます。", "MLX translation prompt": "MLX翻訳プロンプト", "Restore Default Prompt": "既定のプロンプトに戻す", "High memory": "大容量メモリ", "MLX ASR model": "MLX ASRモデル", "MLX translation model": "MLX翻訳モデル",
        "{source_language} and {target_language} are replaced with the selected language names. Leave this empty to use the default prompt. Changes apply to the next translation.": "{source_language} と {target_language} は選択した言語名に置き換わります。空欄にすると既定のプロンプトを使用します。変更は次回の翻訳から反映されます。",
        "Applies to confirmed transcript history and the two-line current transcription preview below it.": "確定した文字起こし履歴と、その下の2行の現在の文字起こしプレビューに適用されます。", "Applies to translations added to history after a segment is confirmed.": "区間の確定後に履歴へ追加される翻訳に適用されます。", "Shows the latest unconfirmed translation in two reserved lines below confirmed history. New text replaces the previous preview without hiding confirmed results.": "確定履歴の下に確保された2行へ、最新の未確定翻訳を表示します。新しい文字列は前のプレビューを置き換え、確定結果を隠しません。",
        "Choose 2–10 confirmed lines for each transcript and translation area. Each area also reserves two preview lines, so the combined window can show up to 20 confirmed lines plus 4 preview lines.": "文字起こしと翻訳の各領域に表示する確定行数を2～10行から選択します。各領域にはプレビュー用の2行も確保されるため、結合ウインドウには確定20行とプレビュー4行まで表示できます。", "Unlock the overlay to scroll through earlier results, resize it from an edge, or drag its background to move it.": "オーバーレイの固定を解除すると、スクロールして以前の結果を確認したり、端をドラッグしてサイズを変更したり、背景をドラッグして移動したりできます。", "One or more text colors have low contrast against the background.": "背景とのコントラストが低い文字色があります。",
        "Available disk space": "空きディスク容量", "Estimated peak memory": "推定ピークメモリ", "Disk space is checked when the signed app runs.": "署名済みアプリの実行時にディスク容量を確認します。", "Performance on base M1 has not been verified.": "ベースモデルのM1では性能を検証していません。", "View runtime and model third-party notices": "ランタイムとモデルのサードパーティ通知を表示",
        "MLX translation model failed to load — using Apple Translation": "MLX翻訳モデルの読み込みに失敗 — Apple Translationを使用中", "MLX translation model unavailable — using Apple Translation": "MLX翻訳モデルを利用できません — Apple Translationを使用中", "Preparing translation language pack": "翻訳言語パックを準備中", "Translation provider setup failed": "翻訳プロバイダの設定に失敗", "Unsupported translation language pair": "サポートされていない翻訳言語の組み合わせ",
        "Audio system error:": "オーディオシステムエラー：", "Download an MLX model to use automatic language detection.": "自動言語検出を使用するにはMLXモデルをダウンロードしてください。", "No audible input was detected.": "聞き取れる入力が検出されませんでした。", "The detected language is outside the supported set.": "検出した言語はサポート対象外です。", "The transcription language pack is unavailable:": "文字起こし言語パックを利用できません：", "The translation language pack is not installed.": "翻訳言語パックがインストールされていません。", "This language is not supported:": "この言語はサポートされていません：", "Transcription is falling behind real time.": "文字起こし処理がリアルタイムに追いついていません。",
        "Processing delay": "処理に遅延があります", "Reconfiguring audio output": "オーディオ出力を再構成中", "Silence": "無音", "Unsupported language": "サポートされていない言語", "Translation failed — showing transcript": "翻訳に失敗 — 文字起こしを表示", "Translation pack setup failed — showing transcript": "翻訳言語パックの設定に失敗 — 文字起こしを表示",
        "A session starts when capture starts and ends when capture stops. Confirmed transcripts and translations are saved as separate text files. This setting is off by default.": "セッションはキャプチャ開始から停止までです。確定した文字起こしと翻訳を別々のテキストファイルに保存します。初期設定はオフです。", "No folder selected": "フォルダが選択されていません",
        "OST processes audio, transcripts, and translations on this Mac. The app has no feature that uploads or sends your audio, transcript, translation, settings, or saved session files outside your computer.": "OSTは音声、文字起こし、翻訳をこのMac上で処理します。音声、文字起こし、翻訳、設定、保存したセッションファイルをコンピュータ外へアップロードまたは送信する機能はありません。", "Internet access is used only when you choose to download a model. OST receives model files and does not send your content.": "モデルのダウンロードを選択した場合にのみインターネットを使用します。OSTはモデルファイルを受信するだけで、ユーザーの内容は送信しません。", "When Apple Translation is used, macOS may send Apple non-content technical information such as the app identifier and selected language pair. Your audio, transcript, and translation text are not included.": "Apple Translationの使用時、macOSはアプリ識別子や選択した言語の組み合わせなど、翻訳内容を含まない技術情報をAppleへ送信する場合があります。音声、文字起こし、翻訳文は含まれません。",
        "Transcription results appear here.": "文字起こし結果がここに表示されます。", "Confirmed translation results appear here.": "確定した翻訳結果がここに表示されます。", "The current transcription preview appears here.": "現在の文字起こしプレビューがここに表示されます。", "The current translation preview appears here.": "現在の翻訳プレビューがここに表示されます。", "Choose Start from the OST menu bar icon.\nTranscription results appear here.": "メニューバーのOSTアイコンから「開始」を選択してください。\n文字起こし結果がここに表示されます。", "Choose Start from the OST menu bar icon.\nTranslation results appear here.": "メニューバーのOSTアイコンから「開始」を選択してください。\n翻訳結果がここに表示されます。",
        "This example follows the selected window arrangement, confirmed line count, alignment, text styles, background color, and opacity.": "この例には、選択したウインドウ構成、確定行数、配置、文字スタイル、背景色、不透明度が反映されます。",
        "lines": "行", "Preview": "表示例", "The notice could not be loaded.": "通知を読み込めませんでした。", "Checked when the signed app runs": "署名済みアプリの実行時に確認"
    ]

    private static let korean: [String: String] = [
        "Version": "버전",
        "Microphone": "마이크",
        "Microphone input": "마이크 입력",
        "Off": "꺼짐",
        "Speaker diarization": "화자 분리",
        "Speaker": "화자",
        "Sortformer labels up to four speakers per input. Numbers are independent. Restart capture after changes.": "Sortformer가 입력별로 최대 4명의 화자를 구분합니다. 마이크와 시스템 오디오의 화자 번호는 서로 독립적입니다. 변경 후 캡처를 다시 시작하세요.",
        "Enable microphone input separately to label its speakers.": "마이크의 화자를 구분하려면 마이크 입력도 켜세요.",
        "Install Sortformer in Models and restart capture.": "모델 탭에서 Sortformer를 설치하고 캡처를 다시 시작하세요.",
        "Speaker labels unavailable. Transcription continues.": "화자 분리를 사용할 수 없어 음성 인식만 계속합니다.",
        "Low memory. Speaker labels paused until restart.": "메모리가 부족해 캡처를 다시 시작할 때까지 화자 분리를 중지했습니다.",
        "Quiet audio boost": "작은 소리 보정",
        "Apply to": "적용 대상",
        "Microphone only": "마이크만",
        "System audio only": "시스템 오디오만",
        "Both": "둘 다",
        "Boosts quiet sounds for transcription only. Background noise may also increase. Restart capture after changes.": "받아쓰기용 오디오에서만 작은 소리를 키웁니다. 배경 소음도 커질 수 있습니다. 변경 후 캡처를 다시 시작하세요.",
        "Transcribe only": "받아쓰기만",
        "Transcribe and translate": "받아쓰기 및 번역",
        "System audio stays enabled. Microphone input uses the selected input language and providers. Restart capture after changes.": "시스템 오디오는 계속 처리합니다. 마이크 입력에도 선택한 입력 언어와 처리 엔진을 사용합니다. 변경 후 캡처를 재시작하세요.",
        "Capturing both inputs uses more memory and processing time. Use headphones to avoid transcribing speaker audio twice.": "두 입력을 함께 처리하면 메모리와 처리 시간이 늘어납니다. 스피커 소리가 중복으로 받아써지지 않도록 헤드폰을 사용하세요.",
        "Microphone subtitles": "마이크 자막",
        "Microphone transcripts, translations, and live previews use this color and a microphone symbol.": "마이크 받아쓰기, 번역, 실시간 미리보기에 이 색상과 마이크 아이콘을 사용합니다.",
        "Microphone subtitles appear here.": "마이크 자막이 여기에 표시됩니다.",
        "Open Microphone Permission Settings": "마이크 권한 설정 열기",
        "Microphone permission was denied or revoked.": "마이크 권한이 거부되었거나 철회되었습니다.",
        "No microphone is available.": "사용 가능한 마이크가 없습니다.",
        "Microphone capture failed.": "마이크 캡처에 실패했습니다.",
        "Keyword boosting": "주요 용어 우선 인식",
        "Preferred transcription terms": "우선 인식할 받아쓰기 용어",
        "Enter one short term per line, such as PyTorch or a product name. The first 100 unique terms are used.": "PyTorch나 제품명처럼 짧은 용어를 한 줄에 하나씩 입력하세요. 중복을 제외한 처음 100개 용어를 사용합니다.",
        "Qwen3 ASR uses these hints for confirmed transcripts, not live previews. Recognition is not guaranteed. Restart capture after changes.": "Qwen3 ASR이 확정 받아쓰기에 용어를 참고합니다. 실시간 미리보기에는 적용되지 않으며, 인식 결과를 보장하지는 않습니다. 변경 후 캡처를 다시 시작하세요.",
        "Apple Speech does not use these terms. Select Qwen3 ASR to enable keyword boosting.": "Apple Speech에는 이 용어들이 적용되지 않습니다. 주요 용어 우선 인식을 사용하려면 Qwen3 ASR을 선택하세요.",
        "Displayed subtitles": "표시할 자막", "Transcript and translation": "원문과 번역문", "Transcript only": "원문만", "Translation only": "번역문만",
        "Save Subtitles": "자막을 파일로 저장",
        "Turning this off stops saving immediately. Enabling it or changing folders takes effect on the next capture.": "끄면 즉시 저장을 중단합니다. 켜거나 폴더를 변경하면 다음 캡처부터 적용됩니다.",
        "Save up to 1,000 confirmed subtitles from the overlay. Live previews are excluded.": "오버레이의 확정 자막을 최대 1,000개까지 저장합니다. 실시간 미리보기는 제외됩니다.",
        "Could not save subtitles.": "자막을 저장하지 못했습니다.",
        "Choose a writable location and a file that is not being used for session recording.": "쓰기가 가능한 위치에서 세션 기록에 사용 중이지 않은 파일을 선택하세요.",
        "Clear Subtitles": "자막 지우기",
        "Clear subtitles from the overlay?": "오버레이의 자막을 지울까요?",
        "Unsaved subtitles will be lost. Capture and session files are unaffected.": "저장하지 않은 자막은 사라집니다. 캡처와 세션 파일에는 영향을 주지 않습니다.",
        "General": "일반", "Models": "모델", "Appearance": "외형", "Overlay": "오버레이", "Privacy": "개인정보",
        "Close": "닫기", "Cancel": "취소", "Start": "시작", "Stop": "중지", "Quit": "종료", "Settings…": "설정…",
        "App language": "App 표시 언어", "English": "영어", "Chinese": "중국어", "Chinese (Simplified)": "중국어(간체)", "Chinese (Traditional)": "중국어(번체)", "Japanese": "일본어", "Korean": "한국어",
        "Input language": "입력 언어", "Target language": "목표 언어", "Chinese script": "중국어 문자", "Simplified": "간체", "Traditional": "번체", "Automatic detection (MLX ASR)": "자동 감지 (MLX ASR)",
        "Switch between English, Chinese, Japanese, and Korean. Confirmed phrases are translated into the target language. Restart capture after changes.": "영어, 중국어, 일본어, 한국어를 번갈아 말하면 확정된 구간마다 목표 언어로 번역합니다. 변경 후 캡처를 다시 시작하세요.",
        "Endpoint detection (EPD)": "문장 끝 감지 (EPD)", "Silence interval": "무음 간격", "Transcription provider": "받아쓰기 공급자", "Translation provider": "번역 공급자", "Experimental": "실험적",
        "License": "라이선스",
        "Download size": "다운로드 크기",
        "Queued": "대기 중",
        "Checking disk space": "디스크 공간 확인 중",
        "Downloading": "다운로드 중",
        "Verifying files": "파일 검증 중",
        "Installing": "설치 중",
        "Installed": "설치 완료",
        "Download cancelled": "다운로드 취소됨",
        "Download failed": "다운로드 실패",
        "The model download service is unavailable.": "모델 다운로드 서비스를 사용할 수 없습니다.",
        "The model download could not be started.": "모델 다운로드를 시작하지 못했습니다.",
        "The model download could not be cancelled.": "모델 다운로드를 취소하지 못했습니다.",
        "The downloaded model could not be deleted.": "다운로드한 모델을 삭제하지 못했습니다.",
        "Available models": "사용 가능한 모델", "Download": "다운로드", "Resume": "재개", "Show in Finder": "Finder에서 보기", "Delete Downloaded Model": "다운로드한 모델 삭제", "View license": "라이선스 보기", "Copyright and notices": "저작권 및 고지",
        "Source transcript": "원문", "Confirmed translation": "확정 번역문", "Current translation preview": "현재 번역문 미리보기", "Text size": "글자 크기", "Text color": "글자색", "Background": "배경", "Background color": "배경색", "Opacity": "불투명도",
        "Layout": "배치", "Window arrangement": "창 구성", "Combined window": "한 창에 결합", "Separate transcript and translation": "원문·번역 분리", "Text alignment": "텍스트 정렬", "Left": "좌측", "Center": "가운데", "Right": "우측", "Confirmed lines per area": "영역별 확정 줄 수", "Window controls": "창 조절", "Lock window and pass clicks through": "잠금 및 클릭 통과", "Reset overlay position and size": "오버레이 위치와 크기 초기화", "Overlay window preview": "오버레이 창 미리보기", "Transcript window": "원문 창", "Translation window": "번역 창",
        "Permission": "권한", "Open System Audio Permission Settings": "시스템 오디오 권한 설정 열기", "Session files": "세션 기록", "Save each session to text files": "세션별 기록을 텍스트 파일로 저장", "Choose Folder…": "폴더 선택…", "Data stays on this Mac": "데이터는 이 Mac 안에만 보관됩니다", "Allowed": "허용됨", "Denied or revoked": "거부 또는 철회됨", "Checked when capture starts": "시작할 때 확인",
        "Waiting": "대기 중", "Checking permission": "권한 확인 중", "Preparing models": "모델 준비 중", "Capturing": "캡처 중", "Stopping": "중지 중", "Stopped": "중지됨", "Detected:": "감지:", "Show Overlay": "오버레이 표시", "Hide Overlay": "오버레이 숨기기", "Lock Overlay": "오버레이 잠금", "Unlock Overlay": "오버레이 잠금 해제", "Restart Capture": "캡처 재시작", "Memory pressure — using Apple Translation": "메모리 압박 — Apple Translation 사용 중",
        "Session file recording stopped because a write failed.": "파일에 쓸 수 없어 세션 기록을 중단했습니다.",
        "Choose a folder for session files": "세션 기록 폴더 선택", "Choose": "선택", "The selected folder could not be saved.": "선택한 폴더를 저장하지 못했습니다.", "Session files could not be created in the selected folder.": "선택한 폴더에 세션 파일을 만들지 못했습니다.",
        "System audio permission was denied.": "시스템 오디오 권한이 거부되었습니다.", "System audio permission was revoked.": "시스템 오디오 권한이 철회되었습니다.", "No audio output device is available.": "사용 가능한 출력 장치가 없습니다.", "The selected local model could not be loaded.": "선택한 로컬 모델을 불러오지 못했습니다.",
        "Download Model": "모델 다운로드", "Agree to License and Download": "라이선스에 동의하고 다운로드", "The model can be downloaded again later.": "필요할 때 모델을 다시 다운로드할 수 있습니다.", "Changes to the app language are applied immediately.": "App 표시 언어 변경은 즉시 적용됩니다.", "%.1f sec": "%.1f초",
        "A pause stabilizes the current segment for translation. A short pause does not force a new visible line. Restart capture after changing this value.": "이 시간만큼 음성이 끊기면 현재 구간을 안정화해 번역합니다. 짧은 멈춤만으로 표시 줄을 강제로 바꾸지는 않습니다. 변경 후 캡처를 다시 시작하면 적용됩니다.",
        "Provider and model changes apply when the next capture starts.": "공급자와 모델 변경은 다음 캡처 시작부터 적용됩니다.", "MLX translation prompt": "MLX 번역 프롬프트", "Restore Default Prompt": "기본 프롬프트로 복원", "High memory": "고메모리", "MLX ASR model": "MLX ASR 모델", "MLX translation model": "MLX 번역 모델",
        "{source_language} and {target_language} are replaced with the selected language names. Leave this empty to use the default prompt. Changes apply to the next translation.": "{source_language}와 {target_language}는 선택한 언어 이름으로 바뀝니다. 비워두면 기본 프롬프트를 사용합니다. 변경 사항은 다음 번역부터 적용됩니다.",
        "Applies to confirmed transcript history and the two-line current transcription preview below it.": "확정된 받아쓰기 기록과 그 아래의 현재 받아쓰기 미리보기 2줄에 적용됩니다.", "Applies to translations added to history after a segment is confirmed.": "구간이 확정된 후 기록에 추가되는 번역에 적용됩니다.", "Shows the latest unconfirmed translation in two reserved lines below confirmed history. New text replaces the previous preview without hiding confirmed results.": "확정 기록 아래에 예약된 2줄에 최신 미확정 번역을 표시합니다. 새 내용은 이전 미리보기를 교체하며 확정 결과를 가리지 않습니다.",
        "Choose 2–10 confirmed lines for each transcript and translation area. Each area also reserves two preview lines, so the combined window can show up to 20 confirmed lines plus 4 preview lines.": "각 원문 및 번역 영역의 확정 줄 수를 2–10줄로 선택합니다. 각 영역에는 미리보기 2줄이 별도로 예약되므로 결합 창에는 확정 20줄과 미리보기 4줄까지 표시됩니다.", "Unlock the overlay to scroll through earlier results, resize it from an edge, or drag its background to move it.": "오버레이 잠금을 해제하면 스크롤로 이전 결과를 볼 수 있습니다. 가장자리를 드래그해 크기를 조절하거나 배경을 드래그해 창을 이동할 수 있습니다.", "One or more text colors have low contrast against the background.": "배경과 대비가 낮은 글자색이 있습니다.",
        "Available disk space": "사용 가능한 디스크 공간", "Estimated peak memory": "예상 최대 메모리", "Disk space is checked when the signed app runs.": "서명된 앱을 실행할 때 디스크 공간을 확인합니다.", "Performance on base M1 has not been verified.": "기본형 M1에서 성능을 검증하지 않았습니다.", "View runtime and model third-party notices": "런타임 및 모델의 서드파티 고지 보기",
        "MLX translation model failed to load — using Apple Translation": "MLX 번역 모델 불러오기 실패 — Apple Translation 사용 중", "MLX translation model unavailable — using Apple Translation": "MLX 번역 모델을 사용할 수 없음 — Apple Translation 사용 중", "Preparing translation language pack": "번역 언어 팩 준비 중", "Translation provider setup failed": "번역 공급자 설정 실패", "Unsupported translation language pair": "지원하지 않는 번역 언어 쌍",
        "Audio system error:": "오디오 시스템 오류:", "Download an MLX model to use automatic language detection.": "자동 언어 감지를 사용하려면 MLX 모델을 다운로드하세요.", "No audible input was detected.": "들을 수 있는 입력이 감지되지 않았습니다.", "The detected language is outside the supported set.": "감지한 언어가 지원 범위를 벗어났습니다.", "The transcription language pack is unavailable:": "받아쓰기 언어 팩을 사용할 수 없음:", "The translation language pack is not installed.": "번역 언어 팩이 설치되지 않았습니다.", "This language is not supported:": "지원하지 않는 언어:", "Transcription is falling behind real time.": "받아쓰기 처리가 실시간보다 늦어지고 있습니다.",
        "Processing delay": "처리 지연", "Reconfiguring audio output": "오디오 출력 재구성 중", "Silence": "무음", "Unsupported language": "지원하지 않는 언어", "Translation failed — showing transcript": "번역 실패 — 원문 표시", "Translation pack setup failed — showing transcript": "번역 언어 팩 설정 실패 — 원문 표시",
        "A session starts when capture starts and ends when capture stops. Confirmed transcripts and translations are saved as separate text files. This setting is off by default.": "세션은 캡처를 시작한 때부터 중지할 때까지입니다. 확정된 원문과 번역을 각각 별도 텍스트 파일로 저장합니다. 기본값은 꺼짐입니다.", "No folder selected": "선택한 폴더 없음",
        "OST processes audio, transcripts, and translations on this Mac. The app has no feature that uploads or sends your audio, transcript, translation, settings, or saved session files outside your computer.": "OST는 오디오, 원문, 번역을 이 Mac에서 처리합니다. 오디오, 원문, 번역, 설정 또는 저장한 세션 파일을 사용자의 컴퓨터 밖으로 업로드하거나 전송하는 기능이 존재하지 않습니다.", "Internet access is used only when you choose to download a model. OST receives model files and does not send your content.": "인터넷은 사용자가 모델 다운로드를 선택한 경우에만 사용됩니다. OST는 모델 파일만 받으며 사용자의 내용을 보내지 않습니다.", "When Apple Translation is used, macOS may send Apple non-content technical information such as the app identifier and selected language pair. Your audio, transcript, and translation text are not included.": "Apple Translation을 사용하면 macOS가 앱 식별자와 선택한 언어 쌍처럼 번역 내용을 포함하지 않는 기술 정보를 Apple에 보낼 수 있습니다. 오디오, 원문과 번역문은 포함되지 않습니다.",
        "Transcription results appear here.": "여기에 받아쓰기 결과가 표시됩니다.", "Confirmed translation results appear here.": "여기에 확정 번역 결과가 표시됩니다.", "The current transcription preview appears here.": "여기에 현재 받아쓰기 미리보기가 표시됩니다.", "The current translation preview appears here.": "여기에 현재 번역 미리보기가 표시됩니다.", "Choose Start from the OST menu bar icon.\nTranscription results appear here.": "메뉴 막대의 OST 아이콘에서 ‘시작’을 선택하세요.\n여기에 받아쓰기 결과가 표시됩니다.", "Choose Start from the OST menu bar icon.\nTranslation results appear here.": "메뉴 막대의 OST 아이콘에서 ‘시작’을 선택하세요.\n여기에 번역 결과가 표시됩니다.",
        "This example follows the selected window arrangement, confirmed line count, alignment, text styles, background color, and opacity.": "이 예시는 선택한 창 구성, 확정 줄 수, 정렬, 글자 스타일, 배경색과 불투명도를 반영합니다.",
        "lines": "줄", "Preview": "표시 예시", "The notice could not be loaded.": "고지 내용을 읽을 수 없습니다.", "Checked when the signed app runs": "서명된 앱 실행 시 확인"
    ]
}
