import Foundation
import UIKit
import UserNotifications

/// 常用 App URL Scheme 启动库与原生系统工具（剪贴板 / 本地通知 / 设备信息）。
enum AppLauncher {
    static let schemeMap: [String: String] = [
        // 社交 / 通讯
        "微信": "weixin://",
        "wechat": "weixin://",
        "com.tencent.xin": "weixin://",
        "qq": "mqq://",
        "QQ": "mqq://",
        "企业微信": "wxwork://",
        "钉钉": "dingtalk://",
        "飞书": "lark://",
        "微博": "sinaweibo://",
        "小红书": "xhsdiscover://",
        "知乎": "zhihu://",
        "豆瓣": "douban://",
        "telegram": "tg://",
        "whatsapp": "whatsapp://",
        "discord": "discord://",
        "twitter": "twitter://",
        "x": "twitter://",
        "instagram": "instagram://",
        // 电商 / 支付 / 本地生活
        "支付宝": "alipays://",
        "alipay": "alipays://",
        "淘宝": "taobao://",
        "天猫": "tmall://",
        "京东": "openApp.jdMobile://",
        "拼多多": "pinduoduo://",
        "闲鱼": "fleamarket://",
        "得物": "duapp://",
        "美团": "imeituan://",
        "美团外卖": "meituanwaimai://",
        "饿了么": "eleme://",
        "大众点评": "dianping://",
        "盒马": "boxhorse://",
        "滴滴出行": "diditaxi://",
        "高德地图": "iosamap://",
        "百度地图": "baidumap://",
        "携程": "ctrip://",
        "飞猪": "fliggy://",
        "12306": "cn12306://",
        // 视频 / 音乐 / 资讯
        "抖音": "snssdk1128://",
        "抖音极速版": "snssdk2329://",
        "快手": "kwai://",
        "快手极速版": "ksnebula://",
        "哔哩哔哩": "bilibili://",
        "b站": "bilibili://",
        "爱奇艺": "qiyi-iphone://",
        "腾讯视频": "tenvideo://",
        "优酷": "youku://",
        "芒果TV": "imgotv://",
        "网易云音乐": "orpheus://",
        "QQ音乐": "qqmusic://",
        "酷狗音乐": "kugouURL://",
        "汽水音乐": "luna://",
        "喜马拉雅": "iting://",
        "今日头条": "snssdk141://",
        "百度": "baiduboxapp://",
        "夸克": "quark://",
        "youtube": "youtube://",
        // 工具 / 系统
        "设置": "App-Prefs://",
        "Safari": "https://www.apple.com",
        "快捷指令": "shortcuts://",
        "备忘录": "mobilenotes://",
        "日历": "calshow://",
        "相册": "photos-redirect://",
        "App Store": "itms-apps://",
        "邮件": "message://",
        "WPS": "KingsoftOfficeApp://",
        "百度网盘": "baiduyun://",
        "阿里云盘": "smartdrive://"
    ]

    static func resolveScheme(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mapped = schemeMap[trimmed] ?? schemeMap[trimmed.lowercased()] {
            return mapped
        }
        if trimmed.contains("://") {
            return trimmed
        }
        return "\(trimmed)://"
    }

    static func openApp(_ nameOrScheme: String, completion: @escaping (Bool, String) -> Void) {
        let scheme = resolveScheme(nameOrScheme)
        guard let url = URL(string: scheme) else {
            completion(false, scheme)
            return
        }
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:]) { opened in
                completion(opened, scheme)
            }
        }
    }

    static func setClipboard(_ text: String) {
        DispatchQueue.main.async {
            UIPasteboard.general.string = text
        }
    }

    static func getClipboard() -> String {
        if Thread.isMainThread {
            return UIPasteboard.general.string ?? ""
        }
        var text = ""
        DispatchQueue.main.sync {
            text = UIPasteboard.general.string ?? ""
        }
        return text
    }

    static func sendNotification(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false)
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger)
            center.add(req, withCompletionHandler: nil)
        }
    }

    static func orientationName() -> String {
        var orientation: UIDeviceOrientation = .unknown
        if Thread.isMainThread {
            orientation = UIDevice.current.orientation
        } else {
            DispatchQueue.main.sync { orientation = UIDevice.current.orientation }
        }
        switch orientation {
        case .portrait: return "portrait"
        case .portraitUpsideDown: return "portrait_upside_down"
        case .landscapeLeft: return "landscape_left"
        case .landscapeRight: return "landscape_right"
        default:
            let bounds = UIScreen.main.bounds
            return bounds.width > bounds.height ? "landscape" : "portrait"
        }
    }
}
