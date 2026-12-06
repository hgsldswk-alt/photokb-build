import StoreKit
import SwiftUI
import UIKit

enum MoreAppsLanguage: String, CaseIterable {
    case en
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case ja

    static var appLanguage: Self {
        let matches = Bundle.preferredLocalizations(
            from: allCases.map(\.rawValue), forPreferences: Bundle.main.preferredLocalizations
        )
        return matches.first.flatMap(Self.init(rawValue:)) ?? .en
    }

    var stringsBundle: Bundle {
        guard let path = Bundle.main.path(forResource: rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }
}

struct MoreApp: Identifiable {
    enum Group: String {
        case compression, photo, record, timer, health, home, measurement, planning, audio
    }

    struct Copy {
        let name: String
        let subtitle: String
    }

    let id: String
    let group: Group
    let symbol: String
    let colorHex: UInt32
    let en: Copy
    let zhHans: Copy
    let zhHant: Copy
    let ja: Copy

    func copy(in language: MoreAppsLanguage) -> Copy {
        switch language {
        case .en: return en
        case .zhHans: return zhHans
        case .zhHant: return zhHant
        case .ja: return ja
        }
    }

    var iconColor: Color {
        Color(
            red: Double((colorHex >> 16) & 255) / 255,
            green: Double((colorHex >> 8) & 255) / 255,
            blue: Double(colorHex & 255) / 255
        )
    }

    var storeURL: URL? {
        URL(string: "https://apps.apple.com/app/id\(id)")
    }

    static func recommendations(currentID: String, group: Group) -> [MoreApp] {
        let siblings = catalogue.filter { $0.id != currentID }
        return siblings.filter { $0.group == group } + siblings.filter { $0.group != group }
    }

    static let catalogue: [MoreApp] = [
        MoreApp(id: "6837237983", group: .compression, symbol: "arrow.down.right.and.arrow.up.left", colorHex: 0x2450AE,
                en: .init(name: "Compress Photo to KB: Uploads", subtitle: "JPEG File Size Reducer: 200KB"),
                zhHans: .init(name: "照片压缩到KB：200KB", subtitle: "按上传大小限制批量导出JPEG副本"),
                zhHant: .init(name: "照片壓縮到KB：200KB", subtitle: "按上傳容量限制批次匯出JPEG副本"),
                ja: .init(name: "画像圧縮 KB指定｜提出用の写真", subtitle: "応募・提出用にJPEGの容量を調整")),
        MoreApp(id: "6837369107", group: .compression, symbol: "doc.on.doc", colorHex: 0x5A409A,
                en: .init(name: "Merge PDF Offline", subtitle: "Combine Files & Reorder Pages"),
                zhHans: .init(name: "PDF合并器：离线合并与页面排序", subtitle: "拖拽缩略图调页，导出无水印副本"),
                zhHant: .init(name: "PDF合併器：離線合併與頁面排序", subtitle: "拖曳縮圖調頁，匯出無浮水印副本"),
                ja: .init(name: "PDF統合｜書類をひとまとめ", subtitle: "ページの並べ替えと回転、透かしなし")),
        MoreApp(id: "6840640643", group: .compression, symbol: "doc.richtext", colorHex: 0x087171,
                en: .init(name: "Screenshots to A4 PDF", subtitle: "Arrange images for printing"),
                zhHans: .init(name: "截图排版 PDF - 长图分页·聊天记录·页边距", subtitle: "多张图片按顺序排进 A4 打印"),
                zhHant: .init(name: "截圖排版 PDF - 長圖分頁·聊天記錄·頁邊界", subtitle: "多張圖片依序排入 A4 列印"),
                ja: .init(name: "スクショPDFまとめ - 長尺分割・余白調整・一括変換", subtitle: "A4用紙に写真を並べて印刷")),
        MoreApp(id: "6837839943", group: .compression, symbol: "eye.slash", colorHex: 0x9F3B36,
                en: .init(name: "Blur Face: Photo & Video", subtitle: "Hide Faces, Plates & Text"),
                zhHans: .init(name: "照片打码-照片视频人脸马赛克", subtitle: "本机遮挡人脸、车牌与文字"),
                zhHant: .init(name: "照片打碼-相片影片人臉馬賽克", subtitle: "裝置內遮蔽人臉、車牌及文字"),
                ja: .init(name: "写真・動画モザイク - Blur Face", subtitle: "顔・ナンバー・文字を端末内で隠す")),
        MoreApp(id: "6836773977", group: .compression, symbol: "qrcode", colorHex: 0x365370,
                en: .init(name: "Offline QR Card: WiFi Codes", subtitle: "Printable QR Generator"),
                zhHans: .init(name: "离线二维码制卡：分享WiFi", subtitle: "链接转卡片，支持打印与无水印导出"),
                zhHant: .init(name: "離線 QR 碼製卡：分享 WiFi", subtitle: "網址做成桌上立牌，支援列印與無浮水印匯出"),
                ja: .init(name: "WiFi QRコード｜手渡しカード", subtitle: "リンクと連絡先も作成、画像・印刷に")),
        MoreApp(id: "6836673276", group: .photo, symbol: "rectangle.split.2x1", colorHex: 0x2450AE,
                en: .init(name: "Before & After: Photo Collage", subtitle: "Side by Side Comparison"),
                zhHans: .init(name: "前后对比拼图：两张照片拼接", subtitle: "横竖图自动排版，保留原图比例，无水印导出"),
                zhHant: .init(name: "前後對比拼圖：兩張照片拼接", subtitle: "並排或上下排列，加上標籤"),
                ja: .init(name: "ビフォーアフター｜2枚をならべて", subtitle: "施工前後の写真を左右・上下に配置")),
        MoreApp(id: "6840640898", group: .photo, symbol: "camera.filters", colorHex: 0x953B63,
                en: .init(name: "Pink Photo Filter: Batch Tone", subtitle: "Match Colors Across Photos"),
                zhHans: .init(name: "照片统一色调 - 粉色滤镜批量修图", subtitle: "一键套用多张 原尺寸保存不覆盖"),
                zhHant: .init(name: "照片統一色調 - 粉色濾鏡批次修圖", subtitle: "一鍵套用多張 原尺寸儲存不覆蓋"),
                ja: .init(name: "ピンク加工・まとめて - 色補正・プリセット", subtitle: "写真の色味を統一・フィルターで一括保存")),
        MoreApp(id: "6836773816", group: .photo, symbol: "leaf", colorHex: 0x2F6840,
                en: .init(name: "Plant Watering Log: Photo Care", subtitle: "Growth Photos & Soil Reminders"),
                zhHans: .init(name: "植物养护相册：浇水记录 - 盆栽·换盆·植物档案", subtitle: "给每盆设查土提醒，按日期对照叶片照片"),
                zhHant: .init(name: "植物照護相簿：澆水紀錄 - 盆栽·換盆·植物檔案", subtitle: "逐盆設定查土提醒，依日期對照葉片照片"),
                ja: .init(name: "水やり記録｜鉢ごとのアルバム", subtitle: "鉢土の確認を通知、成長を写真に")),
        MoreApp(id: "6840638422", group: .photo, symbol: "iphone", colorHex: 0x5A409A,
                en: .init(name: "CalWall: To Do List Wallpaper", subtitle: "Lock Screen Calendar & Tasks"),
                zhHans: .init(name: "日程壁纸 - 快捷指令·相册背景·双周日历", subtitle: "锁屏月历、年进度与今日清单"),
                zhHant: .init(name: "日程桌布 - 捷徑·相簿背景·兩週檢視", subtitle: "鎖定畫面的月曆、年進度與今日清單"),
                ja: .init(name: "予定が見えるカレンダー壁紙", subtitle: "ロック画面に月間カレンダーと今日の予定を表示")),
        MoreApp(id: "6836794305", group: .record, symbol: "list.bullet.clipboard", colorHex: 0x953B63,
                en: .init(name: "Baby Log: Feeding Tracker", subtitle: "Diaper Changes & Nursing Times"),
                zhHans: .init(name: "宝宝记录：喂奶日记 - 新生儿·奶量·配方奶", subtitle: "快速记下亲喂和换尿布，生成照护交班摘要"),
                zhHant: .init(name: "寶寶記錄：餵奶紀錄 - 新生兒·奶量·配方奶", subtitle: "隨手記下親餵和換尿布，產生照顧交班摘要"),
                ja: .init(name: "おむつ記録｜ミルクと授乳の時間", subtitle: "赤ちゃんのお世話を家族に引き継ぐ")),
        MoreApp(id: "6840637633", group: .record, symbol: "envelope", colorHex: 0x854B1B,
                en: .init(name: "Letters to My Child", subtitle: "Time Capsule for Kids"),
                zhHans: .init(name: "成长信 - 亲子回忆·信件打印·开信提醒", subtitle: "给孩子写信并附照片，内容只存本机"),
                zhHant: .init(name: "成長信 - 親子回憶·信件列印·開信提醒", subtitle: "寫信給孩子並附上相片，內容只存本機"),
                ja: .init(name: "わが子への手紙", subtitle: "写真付きの手紙を端末に保存")),
        MoreApp(id: "6834582845", group: .record, symbol: "banknote", colorHex: 0x2F6840,
                en: .init(name: "Spin & Save: Savings Challenge", subtitle: "Spin daily, save a little"),
                zhHans: .init(name: "今天存多少 - 转盘存钱挑战", subtitle: "每天转一次，随机金额存钱打卡"),
                zhHant: .init(name: "今天存多少 - 轉盤存錢挑戰", subtitle: "每天轉一次，隨機金額存錢打卡"),
                ja: .init(name: "ルーレット貯金 - 毎日の貯金チャレンジ", subtitle: "1日1回回して、少しずつ貯金")),
        MoreApp(id: "6836441884", group: .record, symbol: "number", colorHex: 0x5A409A,
                en: .init(name: "Crochet Counter: Track Rows", subtitle: "Knitting Stitch & Pattern Log"),
                zhHans: .init(name: "钩织计数：钩针行数计数器", subtitle: "导入图解跟织，凑满一圈针数自动进下一圈"),
                zhHant: .init(name: "鉤織計數：鉤針段數計數器", subtitle: "匯入織圖跟織，數滿一圈針目自動進下一圈"),
                ja: .init(name: "段数カウンター｜ひと目ずつ", subtitle: "かぎ針・棒針の作品メモと進捗管理")),
        MoreApp(id: "6840640308", group: .record, symbol: "checkmark.circle", colorHex: 0x953B63,
                en: .init(name: "Beauty Inventory: Rebuy List", subtitle: "Dislikes List/Would Repurchase"),
                zhHans: .init(name: "试用回购卡 - 化妆品记录·口红试色·小样", subtitle: "拍包装记妆效，购物时再拍一张就能找旧结论"),
                zhHant: .init(name: "試用回購卡 - 化妝品紀錄·唇膏試色·色號", subtitle: "拍包裝存妝效，採買時再拍一張就能查上次心得"),
                ja: .init(name: "コスメお試し・リピート記録", subtitle: "パッケージを撮って使用感や買い直す候補を記録")),
        MoreApp(id: "6840640486", group: .record, symbol: "suit.club", colorHex: 0x087171,
                en: .init(name: "Score Keeper: Mahjong & Cards", subtitle: "Game night scores & settle up"),
                zhHans: .init(name: "麻将记分・打牌记账 - 扑克算分", subtitle: "麻将扑克记分，散场自动结算"),
                zhHant: .init(name: "麻將計分・打牌記帳 - 撲克算分", subtitle: "麻將撲克記分、散場自動結算"),
                ja: .init(name: "麻雀スコア・点数記録 - 収支", subtitle: "麻雀・トランプの得点と精算")),
        MoreApp(id: "6839768316", group: .record, symbol: "briefcase", colorHex: 0x2450AE,
                en: .init(name: "Job Application Tracker: Next", subtitle: "Keep Track & Follow Up"),
                zhHans: .init(name: "求职跟进 - 简历·职位申请·录用通知", subtitle: "投递记录、面试进度与提醒"),
                zhHant: .init(name: "求職跟進 - 履歷·職位申請·錄取通知", subtitle: "投遞紀錄、面試進度與提醒"),
                ja: .init(name: "応募フォロー 就活・転職の応募管理", subtitle: "面接・内定と次の連絡日を記録")),
        MoreApp(id: "6840639010", group: .record, symbol: "book.closed", colorHex: 0x365370,
                en: .init(name: "Brag Log: Career Journal", subtitle: "Keep Proof for Your Review"),
                zhHans: .init(name: "工作成果日志 - 年终总结·述职报告·晋升材料", subtitle: "随手记成就，绩效自评直接用"),
                zhHant: .init(name: "工作成果筆記 - 升遷準備·工作週報·履歷要點", subtitle: "隨手記成就，考核自評可用"),
                ja: .init(name: "仕事の実績ノート", subtitle: "日々の成果を記録して評価面談に活用")),
        MoreApp(id: "6836216649", group: .timer, symbol: "clock", colorHex: 0x365370,
                en: .init(name: "Flip Clock: Full Screen", subtitle: "Retro Desk Display & Widget"),
                zhHans: .init(name: "翻页时钟：全屏桌面时钟 - 番茄钟·秒表·复古翻牌", subtitle: "床头大字显示时间，暗红表盘可设定时启用"),
                zhHant: .init(name: "翻頁時鐘：全螢幕桌鐘 - 番茄鐘·倒數·復古翻牌", subtitle: "床頭大字顯示時間，可排程切換暗紅錶面"),
                ja: .init(name: "パタパタ時計｜机の上の時刻", subtitle: "全画面の置き時計と集中タイマー")),
        MoreApp(id: "6836672658", group: .timer, symbol: "timer", colorHex: 0x9F3B36,
                en: .init(name: "Work Rest Repeat: HIIT Timer", subtitle: "Workout Intervals & Rounds"),
                zhHans: .init(name: "训练间歇计时：运动计时器", subtitle: "练习和休息自动切换，整套方案可发给学员"),
                zhHant: .init(name: "訓練間歇計時：運動計時器", subtitle: "練習與休息自動切換，整套課表可傳給學員"),
                ja: .init(name: "HIITタイマー｜次のセットへ", subtitle: "運動と休憩を自動切替、ラウンド計時")),
        MoreApp(id: "6837217147", group: .timer, symbol: "calendar.badge.clock", colorHex: 0x5A409A,
                en: .init(name: "Countdown Widget: Days Ahead", subtitle: "Track Exam Dates & Milestones"),
                zhHans: .init(name: "重要日期倒数卡：考试倒计时", subtitle: "旅行、生日与纪念日小组件"),
                zhHant: .init(name: "重要日期倒數卡：考試倒數", subtitle: "旅行、生日與紀念日小工具"),
                ja: .init(name: "あと何日｜大切な日のカウントダウン", subtitle: "記念日・試験・旅行のウィジェット")),
        MoreApp(id: "6837217650", group: .timer, symbol: "book", colorHex: 0x087171,
                en: .init(name: "Book Reading Timer: Page Log", subtitle: "Track Time & Session History"),
                zhHans: .init(name: "纸书阅读计时：页码记录 - 书签·阅读目标·书架", subtitle: "统计每本书读了多久，锁屏后仍持续累计"),
                zhHant: .init(name: "紙本書閱讀計時：頁碼記錄", subtitle: "統計每冊讀書時數，鎖定畫面後仍可累計"),
                ja: .init(name: "読書タイマー｜本のつづき", subtitle: "紙の本のページと読む時間を記録")),
        MoreApp(id: "6837368415", group: .timer, symbol: "fork.knife", colorHex: 0x854B1B,
                en: .init(name: "Meal Interval Timer", subtitle: "Track time between meals"),
                zhHans: .init(name: "进餐间隔计时 - 饭点打卡·餐后计时·锁屏", subtitle: "一键记录，两餐间隔随时看"),
                zhHant: .init(name: "用餐間隔計時 - 飯點打卡·飯後計時·即時活動", subtitle: "一鍵記錄，兩餐間隔隨時看"),
                ja: .init(name: "食事の間隔 - 食事記録タイマー", subtitle: "前回の食事からの時間をワンタップで")),
        MoreApp(id: "6838834280", group: .timer, symbol: "clock.badge.checkmark", colorHex: 0x2450AE,
                en: .init(name: "Before 3PM: Waiting Timer", subtitle: "Free Time Before You Leave"),
                zhHans: .init(name: "预约前空档计时 - 出发提醒·准备时间·通勤", subtitle: "算空档，做件小事，到点出门"),
                zhHant: .init(name: "預約前空檔計時 - 出發提醒·準備時間·通勤", subtitle: "算空檔，做件小事，到點出門"),
                ja: .init(name: "出発までの空き時間タイマー", subtitle: "出発までの空き時間を確認して通知")),
        MoreApp(id: "6838245716", group: .timer, symbol: "hourglass", colorHex: 0x9F3B36,
                en: .init(name: "Dinner Prep: 10 Minutes?", subtitle: "How Long It Takes to Prep"),
                zhHans: .init(name: "开饭倒推 - 做饭计时·晚餐倒数·厨房提醒", subtitle: "食谱说备料十分钟？算算几点开工"),
                zhHant: .init(name: "開飯倒推 - 煮飯計時·晚餐倒數·廚房提醒", subtitle: "食譜說備料十分鐘？算算幾點開工"),
                ja: .init(name: "夕食の逆算タイマー", subtitle: "食べ始める時刻から調理の開始を逆算")),
        MoreApp(id: "6835123587", group: .health, symbol: "calendar", colorHex: 0x953B63,
                en: .init(name: "Period Tracker - Private Cycle", subtitle: "Ovulation calendar, no account"),
                zhHans: .init(name: "隐私经期记录-月经排卵日历", subtitle: "无需注册 没有广告 数据只在手机"),
                zhHant: .init(name: "隱私經期記錄-月經排卵日曆", subtitle: "免註冊 無廣告 資料只在手機"),
                ja: .init(name: "生理記録 オフライン｜わたしの周期メモ", subtitle: "経血量と気分をプライベートに記録")),
        MoreApp(id: "6840638930", group: .health, symbol: "chart.xyaxis.line", colorHex: 0x5A409A,
                en: .init(name: "Weight & Cycle Chart", subtitle: "Track Your Cycle & Weight"),
                zhHans: .init(name: "经期体重 - 月经周期·七日平均·月度折线图", subtitle: "同一张图看体重起伏和经期"),
                zhHant: .init(name: "經期體重 - 月經週期·七日平均·每月折線圖", subtitle: "同一張圖看體重起伏和經期"),
                ja: .init(name: "体重と生理周期のグラフ", subtitle: "体重の変化と生理周期をひとつのグラフで確認")),
        MoreApp(id: "6835021169", group: .health, symbol: "heart.text.square", colorHex: 0x9F3B36,
                en: .init(name: "BP Log: Family Blood Pressure", subtitle: "Offline Family BP & Sugar Log"),
                zhHans: .init(name: "血压记录 血压心率日记 - 早晚平均·趋势图·周统计", subtitle: "全家血压血糖体重 大字好记"),
                zhHant: .init(name: "血壓記錄 血壓心率日記 - 早晚平均·趨勢圖·每週統計", subtitle: "全家血壓血糖體重 大字好記"),
                ja: .init(name: "血圧手帳｜家族の数値ノート", subtitle: "朝晩の平均とグラフ、大きな文字で入力")),
        MoreApp(id: "6837218230", group: .health, symbol: "drop", colorHex: 0x2450AE,
                en: .init(name: "Water Log: One Tap", subtitle: "Daily intake & cup presets"),
                zhHans: .init(name: "一键饮水记录 - 喝水·提醒·小组件", subtitle: "喝完点一下，今日饮水一眼可见"),
                zhHant: .init(name: "一鍵飲水紀錄 - 喝水·提醒·小工具", subtitle: "喝完點一下，今日飲水一目了然"),
                ja: .init(name: "水分摂取量｜ひと口ログ - 水分補給・飲水管理", subtitle: "飲んだ量をすぐ入力、毎日の目標と通知")),
        MoreApp(id: "6837368602", group: .health, symbol: "face.smiling", colorHex: 0x854B1B,
                en: .init(name: "Mood Calendar: Daily Tiles", subtitle: "Daily Mood Check-In"),
                zhHans: .init(name: "心情日历（每日心情色块）", subtitle: "点一下记心情，月底一屏回看"),
                zhHant: .init(name: "心情日曆（每日心情色塊）", subtitle: "點一下記心情，月底一眼回顧"),
                ja: .init(name: "気分カレンダー｜ひと色日記", subtitle: "選んだ色で毎日の気持ちを振り返る")),
        MoreApp(id: "6840638342", group: .health, symbol: "figure.strengthtraining.traditional", colorHex: 0x2F6840,
                en: .init(name: "Bodyweight Progression Log", subtitle: "Calisthenics Workout Log"),
                zhHans: .init(name: "徒手进阶表 - 引体向上·深蹲·平板支撑", subtitle: "俯卧撑进阶与徒手训练记录"),
                zhHant: .init(name: "徒手進階表 - 引體向上·深蹲·棒式", subtitle: "伏地挺身進階與徒手訓練紀錄"),
                ja: .init(name: "自重トレーニング記録", subtitle: "腕立て伏せやスクワットの進歩を記録")),
        MoreApp(id: "6837842168", group: .home, symbol: "house", colorHex: 0x365370,
                en: .init(name: "Shutoff Map: Water & Breaker", subtitle: "Find main valve & label panel"),
                zhHans: .init(name: "家庭应急卡-总水阀电闸位置", subtitle: "用远近照片标出水电气开关，没网也能查"),
                zhHant: .init(name: "家庭應急卡-總水閥電閘位置", subtitle: "用遠近照片標示水電瓦斯開關，沒網路也能查"),
                ja: .init(name: "住まいの緊急連絡カード", subtitle: "元栓とブレーカーの場所を写真で記録")),
        MoreApp(id: "6837843069", group: .home, symbol: "shippingbox", colorHex: 0x953B63,
                en: .init(name: "Toy Rotation: Bin Swap Timer", subtitle: "Snap a bin, swap toys weekly"),
                zhHans: .init(name: "玩具轮换-宝宝玩具收纳提醒", subtitle: "拍照建档，到期优先换出收得最久的一箱"),
                zhHant: .init(name: "玩具輪換-寶寶玩具收納提醒", subtitle: "拍照建檔，到期優先換出收得最久的那箱"),
                ja: .init(name: "おもちゃ入れ替えリスト", subtitle: "収納箱を撮影しておもちゃの入れ替えを管理")),
        MoreApp(id: "6838423986", group: .home, symbol: "sofa", colorHex: 0x087171,
                en: .init(name: "Couch Stain Rescue", subtitle: "Upholstery Care Guide"),
                zhHans: .init(name: "沙发去渍急救卡 - 清洁指南·咖啡渍·油渍", subtitle: "按布料护理标签查污渍处理步骤，离线也能看"),
                zhHant: .init(name: "沙發去漬急救卡 - 清潔指南·咖啡漬·油漬", subtitle: "按布料保養標籤查污漬處理步驟，離線可看"),
                ja: .init(name: "ソファのシミ対処ガイド", subtitle: "生地の取扱表示に合わせて手入れの手順を確認")),
        MoreApp(id: "6838834510", group: .home, symbol: "doc.text", colorHex: 0x5A409A,
                en: .init(name: "Warranty Tracker: Receipt Keep", subtitle: "Remind before warranty expires"),
                zhHans: .init(name: "保修小票-保修到期提醒 - 票据扫描·延保·序列号", subtitle: "拍小票存凭证 退货证件到期也提醒"),
                zhHant: .init(name: "保修小票-保固到期提醒 - 文字辨識·延長保固·序號", subtitle: "拍收據存憑證 退貨證件到期也提醒"),
                ja: .init(name: "保証期限とレシート管理", subtitle: "レシートを撮影し、保証や返品の期限を通知")),
        MoreApp(id: "6841868405", group: .home, symbol: "trash", colorHex: 0x2F6840,
                en: .init(name: "Trash Day Reminder Calendar", subtitle: "Garbage & recycling alerts"),
                zhHans: .init(name: "垃圾收集日 - 倒垃圾提醒", subtitle: "前一晚提醒明天倒什么垃圾"),
                zhHant: .init(name: "垃圾收集日 - 倒垃圾提醒", subtitle: "前一晚提醒明天倒什麼垃圾"),
                ja: .init(name: "ゴミの日カレンダー - 収集日通知", subtitle: "ゴミ出し忘れ防止アラーム・分別メモ")),
        MoreApp(id: "6836803347", group: .home, symbol: "fork.knife", colorHex: 0x854B1B,
                en: .init(name: "Family Recipe Keeper & Cards", subtitle: "Recipe Card Maker & Cookbook"),
                zhHans: .init(name: "离线食谱卡：个人食谱本 - 食材清单·下厨模式·份数换算", subtitle: "粘贴家常菜谱整理成步骤，私房备注只存本机"),
                zhHant: .init(name: "離線食譜卡：個人食譜簿 - 自建食譜·食材清單·下廚模式", subtitle: "貼上家常料理做法整理成步驟，私房備註留在本機"),
                ja: .init(name: "レシピノート｜うちの定番料理", subtitle: "材料と作り方を写真付きカードに")),
        MoreApp(id: "6837218239", group: .measurement, symbol: "arrow.left.arrow.right", colorHex: 0x2450AE,
                en: .init(name: "Unit Converter Side by Side", subtitle: "All results at a glance"),
                zhHans: .init(name: "常用单位并排换算 - 重量·容积·公制英制", subtitle: "输入一次，常用结果一起看"),
                zhHant: .init(name: "常用單位並排換算 - 重量·容量·公英制", subtitle: "輸入一次，常用結果一起看"),
                ja: .init(name: "単位変換｜ならべて早見 - 重量換算・小さじ換算・華氏摂氏", subtitle: "重さ・容量・温度・速さを一括表示")),
        MoreApp(id: "6837217916", group: .measurement, symbol: "plus.forwardslash.minus", colorHex: 0x365370,
                en: .init(name: "Tape Sum: Adding Calculator", subtitle: "Editable Lists & Running Total"),
                zhHans: .init(name: "纸带计算器：清单加总 - 流水账·小计·报销核算", subtitle: "粘贴聊天金额，改单笔就重算，可逐行加备注"),
                zhHant: .init(name: "紙帶計算機：清單加總 - 流水帳·小計·報帳核對", subtitle: "貼上聊天金額，改一筆即重算，可逐行加備註"),
                ja: .init(name: "メモ付き電卓｜足し算リスト", subtitle: "金額を1件ずつ直せる合計表")),
        MoreApp(id: "6836216013", group: .measurement, symbol: "level", colorHex: 0x087171,
                en: .init(name: "Level & Angle Finder Tool", subtitle: "Bubble level, slope & plumb"),
                zhHans: .init(name: "水平仪-角度测量 坡度仪", subtitle: "气泡水平 坡度 铅垂 挂画对齐"),
                zhHant: .init(name: "水平儀-角度測量 坡度儀", subtitle: "氣泡水平 坡度 鉛垂 掛畫對齊"),
                ja: .init(name: "水平器 - 角度計・傾斜計", subtitle: "水準器・勾配・垂直をすぐ測れる")),
        MoreApp(id: "6836773656", group: .measurement, symbol: "ruler", colorHex: 0x854B1B,
                en: .init(name: "Remodel: Flooring Calculator", subtitle: "Paint Coverage & Box Estimates"),
                zhHans: .init(name: "装修尺寸：地板用量计算 - 墙面面积·材料损耗·施工估料", subtitle: "按涂料覆盖率和刷漆遍数估算要买几桶"),
                zhHant: .init(name: "裝修尺寸：地板用量計算 - 坪數·損耗·施工估料", subtitle: "按油漆覆蓋率和粉刷道數試算要買幾桶"),
                ja: .init(name: "塗料計算｜DIYの材料見積もり", subtitle: "床材・板材・塗料の必要量を見積もり")),
        MoreApp(id: "6837842130", group: .measurement, symbol: "truck.box", colorHex: 0x5A409A,
                en: .init(name: "Tandem Slide Calc: Axle Weight", subtitle: "Scale ticket to legal in 1 try"),
                zhHans: .init(name: "卡车轴荷试算", subtitle: "用过磅数据估算挂车滑轴调整量"),
                zhHant: .init(name: "卡車軸重試算", subtitle: "用地磅資料估算拖車滑軸調整量"),
                ja: .init(name: "トラック軸重計算", subtitle: "計量票からトレーラーの軸位置調整を試算")),
        MoreApp(id: "6837839664", group: .measurement, symbol: "waveform.path", colorHex: 0x953B63,
                en: .init(name: "Magnetic Field Detector - µT", subtitle: "Metal, Magnets & Wall Nails"),
                zhHans: .init(name: "磁场读数-磁力计探测仪 - 高斯计·微特斯拉·实时曲线", subtitle: "磁场强度、金属磁铁与墙内钉子"),
                zhHant: .init(name: "磁場讀數-磁力計探測儀 - 高斯計·微特斯拉·即時曲線", subtitle: "磁場強度、金屬磁鐵與牆內釘子"),
                ja: .init(name: "磁場メーター - 金属探知・µT", subtitle: "金属・磁石・壁の中の釘を探す")),
        MoreApp(id: "6837839574", group: .measurement, symbol: "location", colorHex: 0x2F6840,
                en: .init(name: "LatLong Field Notes", subtitle: "GPS Coordinates to CSV & GPX"),
                zhHans: .init(name: "经纬度采集-GPS坐标记录", subtitle: "户外测点分项目保存，支持CSV和GPX导出"),
                zhHant: .init(name: "經緯度採集－GPS 座標記錄", subtitle: "依專案儲存測點，支援 CSV 與 GPX 匯出"),
                ja: .init(name: "緯度経度メモ - GPS座標記録", subtitle: "GPSの地点記録とCSV・GPX出力")),
        MoreApp(id: "6838243993", group: .planning, symbol: "phone", colorHex: 0x2F6840,
                en: .init(name: "Keep Close: Call Reminder", subtitle: "Family, Friends & Photo Log"),
                zhHans: .init(name: "亲友联络提醒 - 通话记录·联系朋友·纪念相册", subtitle: "给家人打个电话，留下合照"),
                zhHant: .init(name: "親友聯絡提醒 - 通話紀錄·聯繫朋友·紀念相簿", subtitle: "給家人打通電話，留下合照"),
                ja: .init(name: "Keep Close 親に電話リマインダー", subtitle: "家族・友だちと写真の記録")),
        MoreApp(id: "6840638640", group: .planning, symbol: "gift", colorHex: 0x953B63,
                en: .init(name: "Gift Ideas: They Mentioned It", subtitle: "Gift list & birthday reminders"),
                zhHans: .init(name: "礼物清单-记下TA想要的", subtitle: "生日节日送礼提醒，送过不重复"),
                zhHant: .init(name: "禮物清單-記下TA想要的", subtitle: "生日節日送禮提醒，送過不重複"),
                ja: .init(name: "プレゼントのアイデア帳", subtitle: "贈りたいものを控えて誕生日に思い出せる")),
        MoreApp(id: "6839767880", group: .planning, symbol: "birthday.cake", colorHex: 0x854B1B,
                en: .init(name: "Birthday Freebies Checklist", subtitle: "Free Stuff on Your Birthday"),
                zhHans: .init(name: "生日优惠清单 - 优惠券·会员礼券·使用期限", subtitle: "生日礼注册、领取与到期提醒"),
                zhHant: .init(name: "生日優惠清單 - 優惠券·壽星優惠·會員禮券", subtitle: "生日禮登記、領取與到期提醒"),
                ja: .init(name: "誕生日特典チェックリスト", subtitle: "バースデー無料特典を逃さない")),
        MoreApp(id: "6833913293", group: .planning, symbol: "calendar", colorHex: 0x2450AE,
                en: .init(name: "ShiftCal - Shift Work Calendar", subtitle: "Rotations, Hours & Alarms"),
                zhHans: .init(name: "班历 - 排班日历·倒班轮班助手", subtitle: "四班三倒·护士排班·上班闹钟"),
                zhHant: .init(name: "班曆 - 排班行事曆·輪班助手", subtitle: "護理師、工廠、保全的班表與上班提醒"),
                ja: .init(name: "交代勤務カレンダー｜班歴", subtitle: "休みと出勤を色分け、勤務時間も集計")),
        MoreApp(id: "6839767610", group: .planning, symbol: "list.bullet", colorHex: 0x5A409A,
                en: .init(name: "Dopamine Menu: Three Things", subtitle: "Swap Mindless Scrolling"),
                zhHans: .init(name: "多巴胺菜单：三件小事 - 空闲活动·随机抽取·倒计时", subtitle: "想刷手机时，挑个五分钟的安排，可自建卡片"),
                zhHant: .init(name: "多巴胺選單：三件小事 - 空閒活動·隨機抽選·倒數計時", subtitle: "想滑手機時，挑件五分鐘能做的事，可自訂卡片"),
                ja: .init(name: "ドーパミンメニュー", subtitle: "スマホを眺める代わりに、5分でできることを選ぶ")),
        MoreApp(id: "6835020203", group: .audio, symbol: "text.alignleft", colorHex: 0x2450AE,
                en: .init(name: "Teleprompter: Voice Tracking", subtitle: "Offline Script Reader & Camera"),
                zhHans: .init(name: "提词器-提词拍摄 口播悬浮提词", subtitle: "语音跟读 演讲直播 不限时长"),
                zhHant: .init(name: "提詞器-提詞拍攝 口播懸浮提詞", subtitle: "語音跟讀 演講直播 不限時長"),
                ja: .init(name: "テレプロンプター｜目線そのまま", subtitle: "原稿を表示しながら前面カメラで撮影")),
        MoreApp(id: "6840638957", group: .audio, symbol: "waveform", colorHex: 0x953B63,
                en: .init(name: "Voicemail Keeper", subtitle: "Save Voicemails for Later"),
                zhHans: .init(name: "亲友语音留存 - 音频备份·电话留言·家人录音", subtitle: "声音收藏按人物归档，换机可完整恢复"),
                zhHant: .init(name: "親友語音珍藏 - 音檔備份·電話留言·家人錄音", subtitle: "珍貴聲音依人物收藏，換機可完整還原"),
                ja: .init(name: "大切な声のアルバム", subtitle: "留守番電話や家族の録音を人ごとに保存")),
        MoreApp(id: "6837715340", group: .audio, symbol: "music.note", colorHex: 0x5A409A,
                en: .init(name: "Interval Ear Trainer: TwoNote", subtitle: "Listen, identify, review"),
                zhHans: .init(name: "双音程练耳 - 视唱练耳·相对音高·乐理测验", subtitle: "听两个钢琴音判断相隔几度，错题可重听再练"),
                zhHant: .init(name: "雙音程練耳 - 視唱練耳·相對音高·樂理測驗", subtitle: "聽兩個鋼琴音判斷相隔幾度，錯題可重聽再練"),
                ja: .init(name: "イヤートレーニング｜ふたつの音", subtitle: "ピアノの聞き分けと間違い直し")),
        MoreApp(id: "6837715043", group: .audio, symbol: "speaker.wave.2", colorHex: 0x087171,
                en: .init(name: "Water Eject: ClearPort", subtitle: "Speaker Cleaner & Audio Test"),
                zhHans: .init(name: "扬声器排水声 - 喇叭进水·外放测试·扫频测试", subtitle: "低频辅助音与手机声道自检"),
                zhHant: .init(name: "揚聲器排水聲 - 喇叭進水·外放測試·掃頻測試", subtitle: "低頻輔助音與手機聲道自檢"),
                ja: .init(name: "スピーカー水抜き｜低音チェック", subtitle: "補助音と受話口・左右の聞き比べ")),
        MoreApp(id: "6837222139", group: .audio, symbol: "fan", colorHex: 0x365370,
                en: .init(name: "Overnight Box Fan Sounds", subtitle: "Offline Fan Noise & Timer"),
                zhHans: .init(name: "离线整夜风扇声 - 睡前放松·环境声·后台播放", subtitle: "箱式风扇白噪音，锁屏循环与定时"),
                zhHant: .init(name: "離線整夜風扇聲 - 睡眠計時器·環境聲·背景播放", subtitle: "箱型風扇白噪音，鎖定螢幕循環與定時"),
                ja: .init(name: "扇風機の音｜おやすみの風", subtitle: "一晩再生とゆっくり消えるタイマー")),
    ]
}

@MainActor
struct MoreAppsSection: View {
    let currentID: String
    let group: MoreApp.Group

    @Environment(\.openURL) private var openURL
    @State private var isExpanded = false
    @StateObject private var store = MoreAppsStorePresenter()

    var body: some View {
        let language = MoreAppsLanguage.appLanguage
        let bundle = language.stringsBundle
        let apps = MoreApp.recommendations(currentID: currentID, group: group)

        Section {
            ForEach(apps.prefix(3)) { app in
                row(for: app, language: language, bundle: bundle)
            }
            if apps.count > 3 {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Text(isExpanded ? "Show Less" : "View All", tableName: "MoreApps", bundle: bundle)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityIdentifier("moreApps.toggle")
            }
            if isExpanded {
                ForEach(apps.dropFirst(3)) { app in
                    row(for: app, language: language, bundle: bundle)
                }
            }
        } header: {
            Text("More Useful Tools", tableName: "MoreApps", bundle: bundle)
                .font(.headline)
                .textCase(nil)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("moreApps.title")
        }
    }

    private func row(for app: MoreApp, language: MoreAppsLanguage, bundle: Bundle) -> some View {
        MoreAppsRow(app: app, copy: app.copy(in: language), bundle: bundle) { scene in
            guard let url = app.storeURL else { return }
            store.present(appID: app.id, in: scene) { openURL(url) }
        }
    }
}

@MainActor
private struct MoreAppsRow: View {
    let app: MoreApp
    let copy: MoreApp.Copy
    let bundle: Bundle
    let getApp: (UIWindowScene?) -> Void

    @Environment(\.dynamicTypeSize) private var type
    @State private var anchor = UIView(frame: .zero)

    var body: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))

        Button {
            getApp(anchor.window?.windowScene)
        } label: {
            layout {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: UIImage(systemName: app.symbol) == nil ? "app" : app.symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(app.iconColor, in: RoundedRectangle(cornerRadius: 11))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: copy.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(verbatim: copy.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Text("Get", tableName: "MoreApps", bundle: bundle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.tint)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.tint.opacity(0.12), in: Capsule())
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            MoreAppsSceneAnchor(view: anchor)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityIdentifier("moreApps.get.\(app.id)")
    }
}

private struct MoreAppsSceneAnchor: UIViewRepresentable {
    let view: UIView

    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

@MainActor
private final class MoreAppsStorePresenter: NSObject, ObservableObject, SKOverlayDelegate {
    private var overlay: SKOverlay?
    private var fallback: (() -> Void)?

    func present(appID: String, in scene: UIWindowScene?, fallback: @escaping () -> Void) {
        guard overlay == nil else { return }
        guard let scene, scene.activationState == .foregroundActive else {
            fallback()
            return
        }
        let configuration = SKOverlay.AppConfiguration(appIdentifier: appID, position: .bottom)
        let overlay = SKOverlay(configuration: configuration)
        self.overlay = overlay
        self.fallback = fallback
        overlay.delegate = self
        overlay.present(in: scene)
    }

    nonisolated func storeOverlayDidFailToLoad(_ overlay: SKOverlay, error: Error) {
        let id = ObjectIdentifier(overlay)
        Task { @MainActor [weak self] in
            self?.finish(id, openFallback: true)
        }
    }

    nonisolated func storeOverlayDidFinishDismissal(
        _ overlay: SKOverlay, transitionContext: SKOverlay.TransitionContext
    ) {
        let id = ObjectIdentifier(overlay)
        Task { @MainActor [weak self] in
            self?.finish(id, openFallback: false)
        }
    }

    private func finish(_ id: ObjectIdentifier, openFallback: Bool) {
        guard let overlay, ObjectIdentifier(overlay) == id else { return }
        let action = fallback
        self.overlay = nil
        fallback = nil
        if openFallback { action?() }
    }
}
