// [Neon 20261217] Instant-switching trilingual localization (zh-Hans / ja / en) for AriaS UI.
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case ja
    case en

    static let preferenceKey = "lilas.appLanguage"

    var id: String { rawValue }

    /// Native display name shown inside the Language picker so users can always recognize their own language.
    func pickerLabel(in current: AppLanguage) -> String {
        switch self {
        case .system: return current.t("跟随系统")
        case .zhHans: return "简体中文"
        case .ja: return "日本語"
        case .en: return "English"
        }
    }

    private static let cachedSystemResolved: AppLanguage = {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh"
        if preferred.hasPrefix("ja") { return .ja }
        if preferred.hasPrefix("zh") { return .zhHans }
        return .en
    }()

    var resolved: AppLanguage {
        self == .system ? Self.cachedSystemResolved : self
    }

    var locale: Locale {
        switch resolved {
        case .zhHans, .system: return Locale(identifier: "zh-Hans")
        case .ja: return Locale(identifier: "ja")
        case .en: return Locale(identifier: "en")
        }
    }

    func t(_ zhKey: String) -> String {
        switch resolved {
        case .zhHans, .system:
            return zhKey
        case .ja:
            return Self.jaTable[zhKey] ?? zhKey
        case .en:
            return Self.enTable[zhKey] ?? zhKey
        }
    }

    private static let jaTable: [String: String] = {
        var table: [String: String] = [
        // Common & Appearance
        "设置": "設定",
        "返回": "戻る",
        "完成": "完了",
        "关闭": "閉じる",
        "取消": "キャンセル",
        "确认": "確認",
        "复制": "コピー",
        "已复制": "コピー済み",
        "全部": "すべて",
        "当前": "現在",
        "浅色": "ライト",
        "深色": "ダーク",
        "黑色": "ダーク",
        "跟随系统": "システムに従う",
        "外观与色彩": "外観と表示",
        "语言": "言語 / Language",

        // AlbumHome & Library
        "重新扫描": "再スキャン",
        "导入与扫描": "インポートとスキャン",
        "尚未游玩": "未プレイ",
        "开始游戏": "プレイ開始",
        "继续游玩": "続きからプレイ",
        "我的收藏": "コレクション",
        "搜索与管理": "検索と管理",
        "收藏第一张光盘": "最初のタイトルを追加",
        "从文件夹或 ZIP 导入游戏，封面会印在盘上。": "フォルダまたは ZIP からゲームを読み込むと、ディスクにジャケットが表示されます。",
        "导入游戏": "ゲームをインポート",
        "也可以放入「文件 → AriaS → Games」后下拉刷新": "「ファイル → AriaS → Games」に入れて下に引いて更新もできます",
        "选择文件夹 · 原地游玩": "フォルダを選択・そのまま起動",
        "导入 ZIP 并解压": "ZIP をインポートして展開",
        "全部收藏": "すべてのコレクション",
        "搜索标题或引擎": "タイトルやエンジンを検索",
        "没有匹配的作品": "一致するタイトルがありません",
        "试试清空关键词，或切回「全部」引擎查看。": "検索語をクリアするか、「すべて」に切り替えてみてください。",
        "正在解压并识别引擎…": "展開してエンジンを判定中…",
        "支持中文与日文文件名自动防乱码": "日本語・中国語ファイル名の文字化け防止に対応",
        "不足 1 分钟": "1 分未満",
        "原地直玩": "そのまま起動",
        "本地目录": "ローカル保存",

        // Settings Main
        "游玩体验": "プレイ体験",
        "默认屏幕方向": "デフォルトの画面向き",
        "横屏（默认）": "横向き（デフォルト）",
        "竖屏": "縦向き",
        "默认铺满全屏（裁切留边）": "デフォルトで全画面フィット",
        "游玩时防止自动锁屏": "プレイ中は自動ロックを防ぐ",
        "触感反馈": "触覚フィードバック",
        "游戏悬浮球": "フローティングボール",
        "外观与位置": "外観と配置",
        "对话字体": "セリフ用フォント",
        "将字体放入「文件 → AriaS → Fonts」。支持自定义字体的游戏会使用此选择。": "「ファイル → AriaS → Fonts」にフォントを追加できます。カスタムフォント対応作品に適用されます。",
        "「晚风掠过丁香花丛，今晚也一起推完这一章吧。」": "「夜風がライラックの花を揺らす。今夜もこの章を一緒に読み進めよう。」",
        "系统默认": "システム標準",
        "文字编码": "文字コード",
        "新导入游戏默认编码": "新規ゲームのデフォルト文字コード",
        "仅用于老引擎防乱码（如对话出现火星文时切换），不影响软件界面语言。": "旧エンジンの文字化け防止専用です（セリフが文字化けする時に切替）。アプリの表示言語には影響しません。",
        "自动识别": "自動判定",
        "简体中文": "簡体字中国語",
        "日文原版": "日本語オリジナル",
        "繁体中文": "繁体字中国語",
        "Unicode": "Unicode",
        "引擎与数据": "エンジンとデータ",
        "游戏引擎": "対応エンジン",
        "存储与缓存管理": "ストレージとキャッシュ",
        "手势与操控指南": "ジェスチャーと操作ガイド",
        "问题排查": "トラブルシューティング",
        "Debug 调试模式": "Debug デバッグモード",
        "日志仅保存在本机，可能包含游戏名与文件路径，分享前请检查内容。": "ログは端末内のみに保存されます。共有前にゲーム名やパスが含まれていないかご確認ください。",
        "查看与导出日志": "ログを表示・書き出し",
        "启动诊断日志": "起動診断ログ",
        "正在读取诊断日志…": "診断ログを読み込み中…",
        "关于": "このアプリについて",
        "隐私与免责声明": "プライバシーと免責事項",
        "第三方组件与致谢": "サードパーティと謝辞",

        // Brand Intro & App Icon
        "开屏动画": "起動アニメーション",
        "切换浅色 / 黑色 / 跟随系统时，启动自动播放对应 LilaS 动画；轻点卡片可完整预览。": "ライト／ダーク／システム設定に応じて起動時の LilaS アニメーションが切り替わります。タップでフルプレビュー再生。",
        "完整预览": "プレビュー",
        "深色模式 · 纯黑底": "ダーク · ピュアブラック",
        "浅色模式 · 白底镂空线描": "ライト · 線画アウトライン",
        "跟随系统 · 白底雅灰实心": "システム · エレガントグレー",
        "纯黑底": "ブラック",
        "镂空线描": "線画",
        "雅灰实心": "グレー",
        "深色外观专属 · 纯黑幕布与雪白花体": "ダーク外観専用・漆黒背景と白花文字",
        "浅色外观专属 · 铜版画双细线镂空": "ライト外観専用・銅版画風の繊細な線画",
        "跟随系统专属 · 深丁香雾灰实心花体": "システム連動専用・ライラックグレー花文字",
        "应用图标": "アプリアイコン",
        "默认跟随 iPhone 桌面自动切换浅色、深色与液态玻璃；也可手动锁定为单一图标。": "デフォルトでは iPhone ホーム画面に合わせてライト・ダーク・ティントが自動切替されます。手動で固定も可能です。",
        "纯色玻璃": "ティント",
        "当前设备暂不支持切换桌面图标。": "この端末ではアプリアイコンの変更に対応していません。",
        "当前为容器侧载环境，系统限制无法修改桌面图标；独立安装或上架版可正常切换。": "コンテナ経由のサイドロード環境では iOS の制限によりアイコンを変更できません。通常インストール版でご利用いただけます。",

        // Floating Ball Settings
        "轻点悬浮球圆形展开快捷操作，长按进入完整控制菜单，按住拖动可自由停靠。": "タップでクイック操作を展開、長押しでフルメニューを開きます。ドラッグで自由に配置できます。",
        "操作时不透明度": "操作時の不透明度",
        "静置 3 秒后不透明度": "3 秒待機後の不透明度",
        "圆形快捷球显示「快存 / 快读」": "クイック球に「クイックセーブ／ロード」を表示",
        "圆形快捷球显示「自动 / 快进」": "クイック球に「オート／スキップ」を表示",
        "恢复右上角位置": "右上の初期位置に戻す",

        // Storage
        "存储与缓存": "ストレージとキャッシュ",
        "本地导入游戏": "ローカル保存ゲーム",
        "存档备份快照": "セーブバックアップ",
        "引擎与封面缓存": "エンジン・ジャケットキャッシュ",
        "总计占用": "合計使用量",
        "计算中…": "計算中…",
        "清理引擎缓存与诊断日志": "キャッシュと診断ログを削除",
        "仅清理临时预处理缓存与诊断日志，绝不删除你的游戏文件或存档备份。": "一時キャッシュと診断ログのみ削除します。ゲーム本体やセーブデータは一切削除されません。",
        "缓存与诊断日志已清理": "キャッシュと診断ログを削除しました",
        "确认清理缓存？": "キャッシュを削除しますか？",
        "清理缓存与日志": "キャッシュとログを削除",
        "不会影响已导入的游戏文件和存档快照；部分引擎下次启动时会自动重建缓存。": "ゲームファイルやセーブには影響しません。一部エンジンは次回起動時にキャッシュを再生成します。",

        // Gestures
        "单指轻点 / 滑动": "1 本指タップ／スワイプ",
        "左键点击、推进剧情或拖动游戏内滑块": "左クリック・テキスト送り・スライダー操作",
        "双指轻点": "2 本指タップ",
        "触发游戏右键菜单 / 取消": "右クリックメニュー／キャンセル",
        "双指上下滑动": "2 本指上下スワイプ",
        "模拟鼠标滚轮，用于查看历史对话": "マウスホイール操作（バックログ閲覧など）",
        "悬浮球轻点": "フローティングボールをタップ",
        "就地圆形展开快捷操作球": "その場でクイック操作を展開",
        "悬浮球长按 / 三指轻点": "長押し／3 本指タップ",
        "呼出完整游玩控制面板": "フルコントロールメニューを開く",
        "蓝牙手柄（Xbox / DualSense / Switch Pro）": "Bluetooth コントローラー（Xbox / DualSense / Switch Pro）",
        "A 推进 · B 右键 · X 快存 · Y 按住快进 · L1/R1 滚轮 · Menu 菜单": "A 決定 · B 右クリック · X クイックセーブ · Y 早送り · L1/R1 スクロール · Menu メニュー",

        // Game Detail Sheet
        "作品信息": "作品情報",
        "显示名称": "表示タイトル",
        "作品名称": "タイトル名",
        "识别引擎": "検出エンジン",
        "渲染管线": "描画パイプライン",
        "导入方式": "インポート方式",
        "累计游玩": "プレイ時間",
        "入口文件": "起動ファイル",
        "封面与元数据": "ジャケットと情報",
        "在线自动匹配封面（Bangumi / VNDB）": "オンラインでジャケット取得（Bangumi / VNDB）",
        "在线搜索并选择封面（Bangumi / VNDB）": "オンラインでジャケットを検索・選択（Bangumi / VNDB）",
        "正在从 Bangumi / VNDB 匹配封面…": "Bangumi / VNDB からジャケットを検索中…",
        "正在从 Bangumi / VNDB 搜索候选封面…": "Bangumi / VNDB から候補を検索中…",
        "选择在线封面": "オンラインジャケットを選択",
        "输入日文 / 英文 / 中文作品名": "日本語・英語・中国語のタイトルを入力",
        "搜索": "検索",
        "未找到匹配的封面": "一致するジャケットが見つかりません",
        "可以尝试改用日文原名、英文名或简短关键词重新搜索。": "原題や英語タイトル、短いキーワードで再検索してみてください。",
        "该封面下载失败，请尝试选择其他候选。": "画像の取得に失敗しました。別の候補をお選びください。",
        "从系统相册自选封面": "写真ライブラリから選択",
        "清除自选封面（恢复本地或默认艺术封面）": "カスタムジャケットをリセット",
        "文本与字体": "文字コードとフォント",
        "指定字体": "専用フォント",
        "跟随全局默认": "全体設定に従う",
        "检测到缺 startup.tjs，一键补全": "startup.tjs 不足を検出・自動補完",
        "检查 / 补全 startup.tjs": "startup.tjs を確認／補完",
        "存档备份": "セーブバックアップ",
        "包含存档和游戏设置。重新导入后不会自动关联旧存档。": "セーブデータと設定を含みます。再インポート時は自動紐付けされません。",
        "备份当前存档": "現在のセーブをバックアップ",
        "导出到文件 / iCloud": "ファイル / iCloud へ書き出し",
        "从文件导入": "ファイルから読み込み",

        // Privacy 6 sections
        "1. 纯本地离线运行与零数据收集": "1. 完全ローカル動作・個人データ非収集",
        "AriaS 是一款纯本地运行的视觉小说播放器。本应用无需注册账号，不接入任何第三方广告、数据分析或行为追踪 SDK，也不会向任何服务器上传你的游戏文件、存档、阅读进度、字体或设备标识信息。": "AriaS は端末内のみで動作するローカルビジュアルノベルプレイヤーです。アカウント登録不要で、広告・解析・トラッキング SDK を一切組み込まず、ゲームファイルやセーブデータ、プレイ履歴を外部サーバーへ送信しません。",
        "2. 联网行为与明确边界": "2. ネットワーク通信の範囲",
        "本应用在常规使用与游玩期间完全离线。仅当你主动在作品详情页点击「在线自动匹配封面」时，应用才会按你确认的标题关键词向公开资料库（Bangumi / VNDB）发起单次封面查询；你随时可以选择仅使用本地或相册图片作为封面。": "通常利用およびプレイ中は完全オフラインで動作します。作品詳細で「オンラインでジャケット取得」を手動実行した場合のみ、公開データベース（Bangumi / VNDB）へタイトル検索を行います。ローカル画像や写真のみの使用も自由です。",
        "3. 本地文件访问与隐私保护": "3. ローカルファイルとストレージ権限",
        "应用仅在你通过系统文件选择器或「文件」App 主动导入目录、压缩包、字体或存档时读取对应文件。你可随时在「设置 → 存储与缓存管理」中查看占用并一键清理临时缓存与诊断日志，或直接通过系统「文件」App 管理与删除所有数据。": "ユーザーがシステムファイル選択や「ファイル」アプリで明示的に指定したフォルダ・ZIP・フォント・セーブのみへアクセスします。「設定 → ストレージとキャッシュ」からいつでもキャッシュと診断ログを削除できます。",
        "4. 版权归属与合法副本免责声明": "4. 著作権および正当なコピーに関する免責事項",
        "AriaS 仅提供跨引擎视觉小说本地播放环境，应用本身不内置、不附带、不提供下载，也不分发任何受版权保护的游戏作品、脚本、美术、配音或音乐资源。用户须确保所导入及游玩的全部游戏内容均为个人合法持有的正版副本，并独立承担相关版权与使用责任。": "AriaS はローカル再生環境のみを提供し、著作権保護されたゲーム本体・シナリオ・画像・音声・音楽を一切同梱・配布・提供しません。ユーザーは適法に所有する正当なコピーのみを利用し、その責任を負うものとします。",
        "5. 兼容性、存档安全与责任限制": "5. 互換性・セーブ保護・責任の制限",
        "由于各视觉小说引擎版本及民间补丁差异较大，本应用按「现状」提供，无法保证全部第三方作品或改版补丁 100% 无误运行。建议定期使用内置「存档备份」导出重要存档至本地「文件」或 iCloud，以防卸载或异常退出造成进度丢失。": "各種エンジンやパッチの差異により、すべての作品の完全動作を保証するものではありません。アンインストールや予期せぬ終了に備え、内蔵の「セーブバックアップ」機能で定期的にファイルまたは iCloud へ書き出すことを推奨します。",
        "6. 声明更新与反馈联系": "6. 改定およびお問い合わせ",
        "本隐私与免责声明可能随版本迭代更新。若你在合规、版权或隐私方面有任何疑问或权利通知，请通过应用商店支持页或官方网站支持渠道与开发者联系，我们将及时核实并处理。": "本ポリシーはアップデートに伴い改定される場合があります。プライバシーや著作権に関するお問い合わせは、App Store サポートページまたは公式サイトよりご連絡ください。",

        // Third-party credits
        "关于第三方组件": "サードパーティコンポーネントについて",
        "AriaS 由独立开发者打造，内部集成了多项开放源代码或获合法授权的媒体解码、渲染运行环境与中文字体组件。我们尊重并遵循各上游项目与原作者的版权归属及对应许可协议。": "AriaS は独立開発されており、メディアデコード・描画ランタイム・フォント表示のためにオープンソースおよび正規許諾を受けたサードパーティ技術を利用しています。各プロジェクトおよび権利者のライセンスを尊重します。",
        "多引擎视觉小说运行环境": "マルチエンジン・ビジュアルノベル実行環境",
        "提供 KiriKiri2、Artemis、Siglus / RealLive、BGI / Ethornell、FVP、SoftPAL、CMVS、NScripter / ONScripter、Leaf 及 CrySirror 等跨平台运行兼容支持。": "KiriKiri2・Artemis・Siglus / RealLive・BGI / Ethornell・FVP・SoftPAL・CMVS・NScripter / ONScripter・Leaf・CrySirror などの互換再生環境を提供します。",
        "音视频与图像解码基础库": "音声・映像・画像デコードライブラリ",
        "采用业界通用的开源多媒体与压缩解码组件（包括 OpenAL Soft、Ogg / Vorbis / Opus、libpng、libjpeg-turbo、zlib、FreeType 等）提供本地音频与素材渲染支持。": "OpenAL Soft・Ogg / Vorbis / Opus・libpng・libjpeg-turbo・zlib・FreeType 等の標準的なオープンソースライブラリを使用しています。",
        "内置回退字体 · Noto Sans CJK": "内蔵フォールバックフォント・Noto Sans CJK",
        "用于未指定自定义字体时的清晰中日文显示，遵循 SIL Open Font License 1.1。": "カスタムフォント未指定時の日本語・中国語表示に使用しています（SIL Open Font License 1.1）。",

        // Metal upscale / sharpening
        "画质增强": "画質・超解像",
        "原生": "標準",
        "清透锐化": "CAS 鮮明化",
        "硬件超分": "MetalFX 超解像",
        "Catmull-Rom 视网膜缩放，忠实还原原画。": "Catmull-Rom スケーリングで原画の質感を忠実に再現します。",
        "FidelityFX CAS 自适应锐化，文字立绘更清晰且无白边。": "FidelityFX CAS 鮮明化で文字や立ち絵をくっきり表示（輪郭のにじみを抑制）。",
        "Apple MetalFX GPU 空间超分，低分画面放大更顺滑（不支持时自动回退锐化）。": "Apple MetalFX 空間超解像で低解像度作品を滑らかに拡大（非対応時は CAS へ自動切替）。",

        // Floating quick orb labels
        "右键": "右クリック",
        "适应": "フィット",
        "铺满": "全画面",
        "菜单": "メニュー",
        "退出": "終了",
        "快存": "Qセーブ",
        "快读": "Qロード",
        "自动": "オート",
        "快进": "スキップ",
        "存档": "セーブ",
        "读档": "ロード",
        "历史": "履歴",
        "系统": "システム",
        "隐藏": "非表示",
        "空格": "スペース",
        "输入": "入力",

        // Compatibility Doctor & AI Repair Prompt
        "兼容与排查": "互換診断と修復",
        "运行兼容体检并生成 AI 修复提示词": "互換チェックを実行し AI 修復プロンプトを生成",
        "自动检测 PC 目录嵌套、补丁冲突、乱码编码与报错，并生成已脱敏的 AI 改包提示词。": "PC 版フォルダ構造・パッチ競合・文字コードやエラーを自動診断し、匿名化済みの AI 修復プロンプトを作成します。",
        "兼容体检与 AI 修复": "互換診断・AI 修復",
        "兼容体检 / AI 提示词": "互換診断 / AI プロンプト",
        "自动体检结果": "自動診断結果",
        "AI 适配修复提示词（已自动脱敏）": "AI 修復プロンプト（パス匿名化済み）",
        "复制后直接发给任意 AI 助手（ChatGPT / Claude / DeepSeek 等），AI 会根据 AriaS 引擎规范、目录清单与日志为你生成安全的 PC 包整理方案。": "コピーしてお好みの AI（ChatGPT / Claude / DeepSeek 等）に貼り付けると、AriaS エンジン仕様・ディレクトリ一覧・ログに基づいた安全な PC 版整理手順を提案します。",
        "一键复制给 AI": "AI 用プロンプトをコピー",
        "已复制 AI 提示词": "プロンプトをコピーしました",
        "预览完整提示词内容": "プロンプト全文をプレビュー",
        "正在体检游戏目录与诊断日志…": "ゲームフォルダと診断ログを検査中…",
        "提示：检测到可能属于 Windows 加密壳或引擎底层限制，AI 改包不一定能直接解决，建议同时查看下方原因说明。": "注意：Windows 専用暗号化ローダーまたはエンジン側の制限の可能性があります。AI でのファイル整理だけでは解決できない場合があるため、下の診断内容もご確認ください。",
        "已扫描": "スキャン済み",
        "项": "件",
        "查看日志": "ログを表示",
        "返回游戏库": "ライブラリへ戻る",
        ]
        #if !APP_STORE
        // Support & Sponsor (#if !APP_STORE)
        table["支持与赞助"] = "支援・スポンサー"
        table["爱发电"] = "Afdian"
        table["支持 AriaS 持续维护"] = "AriaS の開発を応援する"
        table["AriaS 由独立开发者利用业余时间持续维护，致力于在 iOS 上提供原生、优雅的多引擎视觉小说体验。全部核心游玩、本地导入与存档功能均完全免费开放；如果 AriaS 陪伴你度过了愉快的推剧时光，欢迎通过爱发电自愿赞助，助力更多引擎适配与体验打磨。"] = "AriaS は個人開発者により継続的に開発されています。すべての基本プレイ・ローカル読み込み・セーブ機能は完全無料です。もし AriaS を気に入っていただけたら、Afdian を通じて任意でご支援いただけると今後のエンジン対応や品質向上の励みになります。"
        table["前往爱发电支持"] = "Afdian で支援する"
        table["复制爱发电链接"] = "Afdian リンクをコピー"
        table["已复制爱发电链接"] = "リンクをコピーしました"
        table["关于赞助与致谢"] = "ご支援と謝辞"
        table["所有赞助均为纯自愿支持，用于覆盖开发与测试设备开销；赞助不会对未赞助用户的任何基础游玩功能设限。衷心感谢每一位让早春丁香继续绽放的支持者。"] = "ご支援はすべて任意であり、開発・検証環境の維持に充てられます。未支援ユーザーの基本プレイ機能が制限されることはありません。温かい応援に心より感謝申し上げます。"
        #endif
        return table
    }()

    private static let enTable: [String: String] = {
        var table: [String: String] = [
        // Common & Appearance
        "设置": "Settings",
        "返回": "Back",
        "完成": "Done",
        "关闭": "Close",
        "取消": "Cancel",
        "确认": "Confirm",
        "复制": "Copy",
        "已复制": "Copied",
        "全部": "All",
        "当前": "Active",
        "浅色": "Light",
        "深色": "Dark",
        "黑色": "Dark",
        "跟随系统": "System",
        "外观与色彩": "Appearance",
        "语言": "Language",

        // AlbumHome & Library
        "重新扫描": "Rescan Library",
        "导入与扫描": "Import & Scan",
        "尚未游玩": "Not played yet",
        "开始游戏": "Play",
        "继续游玩": "Resume",
        "我的收藏": "Collection",
        "搜索与管理": "Search & Manage",
        "收藏第一张光盘": "Add Your First Title",
        "从文件夹或 ZIP 导入游戏，封面会印在盘上。": "Import a folder or ZIP archive to display its cover art on the disc.",
        "导入游戏": "Import Game",
        "也可以放入「文件 → AriaS → Games」后下拉刷新": "Or place game folders in Files → AriaS → Games and pull to refresh",
        "选择文件夹 · 原地游玩": "Select Folder · Play In Place",
        "导入 ZIP 并解压": "Import & Extract ZIP",
        "全部收藏": "All Titles",
        "搜索标题或引擎": "Search title or engine",
        "没有匹配的作品": "No Matching Titles",
        "试试清空关键词，或切回「全部」引擎查看。": "Clear your search or switch the engine filter back to All.",
        "正在解压并识别引擎…": "Extracting & Detecting Engine…",
        "支持中文与日文文件名自动防乱码": "Supports Chinese & Japanese archive filenames",
        "不足 1 分钟": "< 1 min",
        "原地直玩": "In-Place",
        "本地目录": "Local Folder",

        // Settings Main
        "游玩体验": "Gameplay",
        "默认屏幕方向": "Default Orientation",
        "横屏（默认）": "Landscape (Default)",
        "竖屏": "Portrait",
        "默认铺满全屏（裁切留边）": "Aspect Fill by Default",
        "游玩时防止自动锁屏": "Keep Screen Awake",
        "触感反馈": "Haptic Feedback",
        "游戏悬浮球": "Floating Orb",
        "外观与位置": "Style & Position",
        "对话字体": "Dialogue Font",
        "将字体放入「文件 → AriaS → Fonts」。支持自定义字体的游戏会使用此选择。": "Drop fonts into Files → AriaS → Fonts. Titles supporting custom fonts will use this selection.",
        "「晚风掠过丁香花丛，今晚也一起推完这一章吧。」": "\"An evening breeze brushes the lilacs—shall we read through this chapter together tonight?\"",
        "系统默认": "System Default",
        "文字编码": "Text Encoding",
        "新导入游戏默认编码": "Default Script Encoding",
        "仅用于老引擎防乱码（如对话出现火星文时切换），不影响软件界面语言。": "Used only to prevent garbled dialogue in legacy engines; does not change the app UI language.",
        "自动识别": "Auto Detect",
        "简体中文": "Simplified Chinese",
        "日文原版": "Japanese",
        "繁体中文": "Traditional Chinese",
        "Unicode": "Unicode",
        "引擎与数据": "Engines & Data",
        "游戏引擎": "Game Engines",
        "存储与缓存管理": "Storage & Cache",
        "手势与操控指南": "Gestures & Controls",
        "问题排查": "Diagnostics",
        "Debug 调试模式": "Debug Mode",
        "日志仅保存在本机，可能包含游戏名与文件路径，分享前请检查内容。": "Logs stay on this device and may contain game titles or file paths. Review before sharing.",
        "查看与导出日志": "View & Export Logs",
        "启动诊断日志": "Launch Diagnostics",
        "正在读取诊断日志…": "Loading diagnostics…",
        "关于": "About",
        "隐私与免责声明": "Privacy & Disclaimer",
        "第三方组件与致谢": "Third-Party Acknowledgements",

        // Brand Intro & App Icon
        "开屏动画": "Launch Animation",
        "切换浅色 / 黑色 / 跟随系统时，启动自动播放对应 LilaS 动画；轻点卡片可完整预览。": "Matches Light, Dark, or System appearance automatically. Tap any card for a full preview.",
        "完整预览": "Preview",
        "深色模式 · 纯黑底": "Dark · Pure Black",
        "浅色模式 · 白底镂空线描": "Light · Engraved Outline",
        "跟随系统 · 白底雅灰实心": "System · Lilac Slate",
        "纯黑底": "Pure Black",
        "镂空线描": "Outline",
        "雅灰实心": "Slate",
        "深色外观专属 · 纯黑幕布与雪白花体": "Dark mode · Pure black stage with crisp white calligraphy",
        "浅色外观专属 · 铜版画双细线镂空": "Light mode · Fine double-line copperplate outline",
        "跟随系统专属 · 深丁香雾灰实心花体": "System mode · High-contrast misty lilac calligraphy",
        "应用图标": "App Icon",
        "默认跟随 iPhone 桌面自动切换浅色、深色与液态玻璃；也可手动锁定为单一图标。": "Automatically adapts to iPhone Light, Dark, and Tinted home screens, or lock to a single style.",
        "纯色玻璃": "Tinted",
        "当前设备暂不支持切换桌面图标。": "Alternate app icons are not supported on this device.",
        "当前为容器侧载环境，系统限制无法修改桌面图标；独立安装或上架版可正常切换。": "Icon switching is blocked by iOS inside sideload containers (e.g. LiveContainer). Works normally on standalone installs.",

        // Floating Ball Settings
        "轻点悬浮球圆形展开快捷操作，长按进入完整控制菜单，按住拖动可自由停靠。": "Tap to expand quick actions, long-press for the full menu, and drag to reposition freely.",
        "操作时不透明度": "Active Opacity",
        "静置 3 秒后不透明度": "Idle Opacity (After 3s)",
        "圆形快捷球显示「快存 / 快读」": "Show Quick Save / Load in Ring",
        "圆形快捷球显示「自动 / 快进」": "Show Auto / Skip in Ring",
        "恢复右上角位置": "Reset to Top-Right",

        // Storage
        "存储与缓存": "Storage & Cache",
        "本地导入游戏": "Imported Games",
        "存档备份快照": "Save Snapshots",
        "引擎与封面缓存": "Engine & Cover Cache",
        "总计占用": "Total Usage",
        "计算中…": "Calculating…",
        "清理引擎缓存与诊断日志": "Clear Cache & Diagnostic Logs",
        "仅清理临时预处理缓存与诊断日志，绝不删除你的游戏文件或存档备份。": "Removes only temporary cache and logs. Your games and save backups are never touched.",
        "缓存与诊断日志已清理": "Cache and diagnostic logs cleared",
        "确认清理缓存？": "Clear Cache?",
        "清理缓存与日志": "Clear Cache & Logs",
        "不会影响已导入的游戏文件和存档快照；部分引擎下次启动时会自动重建缓存。": "Games and saves remain untouched; engines rebuild temporary caches automatically when needed.",

        // Gestures
        "单指轻点 / 滑动": "Single Tap / Drag",
        "左键点击、推进剧情或拖动游戏内滑块": "Left click, advance dialogue, or drag sliders",
        "双指轻点": "Two-Finger Tap",
        "触发游戏右键菜单 / 取消": "Trigger right-click menu or cancel",
        "双指上下滑动": "Two-Finger Scroll",
        "模拟鼠标滚轮，用于查看历史对话": "Mouse wheel scroll for dialogue backlog",
        "悬浮球轻点": "Tap Floating Orb",
        "就地圆形展开快捷操作球": "Expand circular quick actions in place",
        "悬浮球长按 / 三指轻点": "Long-Press Orb / Three-Finger Tap",
        "呼出完整游玩控制面板": "Open the full in-game control sheet",
        "蓝牙手柄（Xbox / DualSense / Switch Pro）": "Bluetooth Gamepad (Xbox / DualSense / Switch Pro)",
        "A 推进 · B 右键 · X 快存 · Y 按住快进 · L1/R1 滚轮 · Menu 菜单": "A Advance · B Back · X Quick Save · Y Hold Skip · L1/R1 Scroll · Menu",

        // Game Detail Sheet
        "作品信息": "Title Info",
        "显示名称": "Display Title",
        "作品名称": "Title Name",
        "识别引擎": "Detected Engine",
        "渲染管线": "Render Pipeline",
        "导入方式": "Import Mode",
        "累计游玩": "Play Time",
        "入口文件": "Entry File",
        "封面与元数据": "Cover & Metadata",
        "在线自动匹配封面（Bangumi / VNDB）": "Match Cover Online (Bangumi / VNDB)",
        "在线搜索并选择封面（Bangumi / VNDB）": "Search & Pick Cover Online (Bangumi / VNDB)",
        "正在从 Bangumi / VNDB 匹配封面…": "Matching cover from Bangumi / VNDB…",
        "正在从 Bangumi / VNDB 搜索候选封面…": "Searching Bangumi / VNDB covers…",
        "选择在线封面": "Pick Online Cover",
        "输入日文 / 英文 / 中文作品名": "Enter Japanese, English, or Chinese title",
        "搜索": "Search",
        "未找到匹配的封面": "No Matching Covers",
        "可以尝试改用日文原名、英文名或简短关键词重新搜索。": "Try the original Japanese title, English title, or a shorter keyword.",
        "该封面下载失败，请尝试选择其他候选。": "Failed to download this cover. Please try another candidate.",
        "从系统相册自选封面": "Choose Cover from Photos",
        "清除自选封面（恢复本地或默认艺术封面）": "Reset Custom Cover",
        "文本与字体": "Encoding & Font",
        "指定字体": "Custom Font",
        "跟随全局默认": "Follow Global Default",
        "检测到缺 startup.tjs，一键补全": "Missing startup.tjs — Tap to Fix",
        "检查 / 补全 startup.tjs": "Check / Repair startup.tjs",
        "存档备份": "Save Backups",
        "包含存档和游戏设置。重新导入后不会自动关联旧存档。": "Includes saves and settings. Re-importing creates a separate entry.",
        "备份当前存档": "Backup Current Saves",
        "导出到文件 / iCloud": "Export to Files / iCloud",
        "从文件导入": "Import from Files",

        // Privacy 6 sections
        "1. 纯本地离线运行与零数据收集": "1. Offline-First & Zero Data Collection",
        "AriaS 是一款纯本地运行的视觉小说播放器。本应用无需注册账号，不接入任何第三方广告、数据分析或行为追踪 SDK，也不会向任何服务器上传你的游戏文件、存档、阅读进度、字体或设备标识信息。": "AriaS runs entirely on your device. No account is required, no advertising, analytics, or tracking SDKs are included, and none of your games, saves, reading progress, fonts, or device identifiers are ever uploaded.",
        "2. 联网行为与明确边界": "2. Strict Network Boundaries",
        "本应用在常规使用与游玩期间完全离线。仅当你主动在作品详情页点击「在线自动匹配封面」时，应用才会按你确认的标题关键词向公开资料库（Bangumi / VNDB）发起单次封面查询；你随时可以选择仅使用本地或相册图片作为封面。": "AriaS remains completely offline during normal use and gameplay. Network access occurs solely when you manually tap \"Match Cover Online\" in a title's detail view, sending a single lookup query to public databases (Bangumi / VNDB).",
        "3. 本地文件访问与隐私保护": "3. Local Storage & File Permissions",
        "应用仅在你通过系统文件选择器或「文件」App 主动导入目录、压缩包、字体或存档时读取对应文件。你可随时在「设置 → 存储与缓存管理」中查看占用并一键清理临时缓存与诊断日志，或直接通过系统「文件」App 管理与删除所有数据。": "The app accesses only the folders, archives, fonts, or saves you explicitly provide through the system picker or Files app. You can inspect storage and clear temporary caches or diagnostic logs anytime in Settings → Storage & Cache.",
        "4. 版权归属与合法副本免责声明": "4. Copyright & User-Supplied Content Disclaimer",
        "AriaS 仅提供跨引擎视觉小说本地播放环境，应用本身不内置、不附带、不提供下载，也不分发任何受版权保护的游戏作品、脚本、美术、配音或音乐资源。用户须确保所导入及游玩的全部游戏内容均为个人合法持有的正版副本，并独立承担相关版权与使用责任。": "AriaS is strictly a local visual novel player and does not bundle, host, link to, or distribute any copyrighted games, scripts, artwork, voices, or music. Users must supply their own legally obtained copies and are solely responsible for their content.",
        "5. 兼容性、存档安全与责任限制": "5. Compatibility, Saves & Limitation of Liability",
        "由于各视觉小说引擎版本及民间补丁差异较大，本应用按「现状」提供，无法保证全部第三方作品或改版补丁 100% 无误运行。建议定期使用内置「存档备份」导出重要存档至本地「文件」或 iCloud，以防卸载或异常退出造成进度丢失。": "Because visual novel engine versions and community patches vary widely, AriaS is provided \"as is\" without guarantee of universal compatibility. Please export important saves regularly to Files or iCloud using Save Backups.",
        "6. 声明更新与反馈联系": "6. Policy Updates & Contact",
        "本隐私与免责声明可能随版本迭代更新。若你在合规、版权或隐私方面有任何疑问或权利通知，请通过应用商店支持页或官方网站支持渠道与开发者联系，我们将及时核实并处理。": "This notice may be updated alongside future releases. For privacy inquiries, compliance questions, or copyright notices, please reach out via the App Store support page or official website.",

        // Third-party credits
        "关于第三方组件": "About Third-Party Components",
        "AriaS 由独立开发者打造，内部集成了多项开放源代码或获合法授权的媒体解码、渲染运行环境与中文字体组件。我们尊重并遵循各上游项目与原作者的版权归属及对应许可协议。": "AriaS is independently developed and integrates open-source and duly authorized runtime, media decoding, and typography components in accordance with their respective copyright notices and licenses.",
        "多引擎视觉小说运行环境": "Multi-Engine Visual Novel Runtimes",
        "提供 KiriKiri2、Artemis、Siglus / RealLive、BGI / Ethornell、FVP、SoftPAL、CMVS、NScripter / ONScripter、Leaf 及 CrySirror 等跨平台运行兼容支持。": "Provides local compatibility runtimes for KiriKiri2, Artemis, Siglus / RealLive, BGI / Ethornell, FVP, SoftPAL, CMVS, NScripter / ONScripter, Leaf, and CrySirror.",
        "音视频与图像解码基础库": "Audio, Video & Image Decoding Libraries",
        "采用业界通用的开源多媒体与压缩解码组件（包括 OpenAL Soft、Ogg / Vorbis / Opus、libpng、libjpeg-turbo、zlib、FreeType 等）提供本地音频与素材渲染支持。": "Built upon widely adopted open-source media and compression libraries including OpenAL Soft, Ogg / Vorbis / Opus, libpng, libjpeg-turbo, zlib, and FreeType.",
        "内置回退字体 · Noto Sans CJK": "Embedded Fallback Font · Noto Sans CJK",
        "用于未指定自定义字体时的清晰中日文显示，遵循 SIL Open Font License 1.1。": "Provides crisp CJK typography when no custom font is configured, licensed under the SIL Open Font License 1.1.",

        // Metal upscale / sharpening
        "画质增强": "Image Enhancement",
        "原生": "Native",
        "清透锐化": "CAS Sharp",
        "硬件超分": "MetalFX",
        "Catmull-Rom 视网膜缩放，忠实还原原画。": "Catmull-Rom Retina scaling faithful to original artwork.",
        "FidelityFX CAS 自适应锐化，文字立绘更清晰且无白边。": "FidelityFX CAS adaptive sharpening for crisp text and sprites without ringing.",
        "Apple MetalFX GPU 空间超分，低分画面放大更顺滑（不支持时自动回退锐化）。": "Apple MetalFX GPU spatial upscaling for smoother low-res art (falls back to CAS when unsupported).",

        // Floating quick orb labels
        "右键": "Right",
        "适应": "Fit",
        "铺满": "Fill",
        "菜单": "Menu",
        "退出": "Exit",
        "快存": "QSave",
        "快读": "QLoad",
        "自动": "Auto",
        "快进": "Skip",
        "存档": "Save",
        "读档": "Load",
        "历史": "Log",
        "系统": "Sys",
        "隐藏": "Hide",
        "空格": "Space",
        "输入": "Text",

        // Compatibility Doctor & AI Repair Prompt
        "兼容与排查": "Compatibility & Repair",
        "运行兼容体检并生成 AI 修复提示词": "Run Compatibility Doctor & AI Prompt",
        "自动检测 PC 目录嵌套、补丁冲突、乱码编码与报错，并生成已脱敏的 AI 改包提示词。": "Inspect nested folders, patch conflicts, text encoding, and runtime errors, then generate a sanitized AI repair prompt.",
        "兼容体检与 AI 修复": "Compatibility Doctor",
        "兼容体检 / AI 提示词": "Doctor / AI Prompt",
        "自动体检结果": "Inspection Findings",
        "AI 适配修复提示词（已自动脱敏）": "AI Repair Prompt (Sanitized)",
        "复制后直接发给任意 AI 助手（ChatGPT / Claude / DeepSeek 等），AI 会根据 AriaS 引擎规范、目录清单与日志为你生成安全的 PC 包整理方案。": "Paste into any AI assistant (ChatGPT, Claude, DeepSeek, etc.) to get a safe PC-package preparation guide tailored to AriaS engine rules and your logs.",
        "一键复制给 AI": "Copy Prompt for AI",
        "已复制 AI 提示词": "AI Prompt Copied",
        "预览完整提示词内容": "Preview Full Prompt",
        "正在体检游戏目录与诊断日志…": "Inspecting game folder and logs…",
        "提示：检测到可能属于 Windows 加密壳或引擎底层限制，AI 改包不一定能直接解决，建议同时查看下方原因说明。": "Note: A Windows-only encrypted launcher or engine runtime limitation was detected. Repackaging via AI may not resolve it alone—check the findings below.",
        "已扫描": "Scanned",
        "项": "items",
        "查看日志": "View Log",
        "返回游戏库": "Back to Library",
        ]
        #if !APP_STORE
        // Support & Sponsor (#if !APP_STORE)
        table["支持与赞助"] = "Support & Sponsor"
        table["爱发电"] = "Afdian"
        table["支持 AriaS 持续维护"] = "Support AriaS Development"
        table["AriaS 由独立开发者利用业余时间持续维护，致力于在 iOS 上提供原生、优雅的多引擎视觉小说体验。全部核心游玩、本地导入与存档功能均完全免费开放；如果 AriaS 陪伴你度过了愉快的推剧时光，欢迎通过爱发电自愿赞助，助力更多引擎适配与体验打磨。"] = "AriaS is maintained independently to bring a refined native multi-engine visual novel experience to iOS. All core gameplay, local import, and save features remain free forever. If AriaS has made your reading time better, optional support on Afdian helps fund future engine compatibility and polish."
        table["前往爱发电支持"] = "Support on Afdian"
        table["复制爱发电链接"] = "Copy Afdian Link"
        table["已复制爱发电链接"] = "Afdian Link Copied"
        table["关于赞助与致谢"] = "About Sponsorship"
        table["所有赞助均为纯自愿支持，用于覆盖开发与测试设备开销；赞助不会对未赞助用户的任何基础游玩功能设限。衷心感谢每一位让早春丁香继续绽放的支持者。"] = "All sponsorships are purely voluntary and help cover development and testing hardware. No core playback features are ever locked behind donations. Thank you to everyone helping AriaS bloom."
        #endif
        return table
    }()
}

private struct AppLanguageEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppLanguage = .system
}

extension EnvironmentValues {
    var appLanguage: AppLanguage {
        get { self[AppLanguageEnvironmentKey.self] }
        set { self[AppLanguageEnvironmentKey.self] = newValue }
    }
}
