import Foundation
import Security

enum TranslationEngine: String, CaseIterable, Identifiable {
    case appleFast, appleQuality, openAI
    var id: Self { self }
    var isLocal: Bool { self != .openAI }

    var name: String {
        switch self {
        case .appleFast: "Apple 本地 · 极速"
        case .appleQuality: "Apple 本地 · 高质量"
        case .openAI: "OpenAI 实时"
        }
    }

    var requirement: String? {
        switch self {
        case .appleFast:
            if #available(macOS 26, *) { return nil }
            return "需要 macOS 26 或更高版本"
        case .appleQuality:
            if #available(macOS 26.4, *) { return nil }
            return "需要 macOS 26.4 或更高版本"
        case .openAI: return nil
        }
    }

    var hint: String {
        switch self {
        case .appleFast: "语音识别与翻译均在本机完成，适合实时字幕。首次使用可能需要下载语言包。"
        case .appleQuality: "优先使用 Apple 智能，模型不可用时由系统改用本地极速翻译。"
        case .openAI: "音频将发送到 OpenAI，按 API 用量计费。"
        }
    }
}

enum Source: String, CaseIterable, Identifiable {
    case system, microphone
    var id: Self { self }
    var name: String { self == .system ? "系统音频" : "麦克风" }
    var symbol: String { self == .system ? "speaker.wave.2.fill" : "mic.fill" }
    var hint: String {
        self == .system ? "播放视频、播客或会议音频，实时查看双语字幕。" : "对着 Mac 的默认麦克风说话，实时查看双语字幕。"
    }
}

enum Language: String, CaseIterable, Identifiable {
    case zh, en, ja, ko, fr, de, es, pt, it, ru, hi, id, vi
    var id: Self { self }
    var name: String {
        switch self {
        case .zh: "中文"
        case .en: "英语"
        case .ja: "日语"
        case .ko: "韩语"
        case .fr: "法语"
        case .de: "德语"
        case .es: "西班牙语"
        case .pt: "葡萄牙语"
        case .it: "意大利语"
        case .ru: "俄语"
        case .hi: "印地语"
        case .id: "印度尼西亚语"
        case .vi: "越南语"
        }
    }
    var nativeName: String {
        Locale(identifier: rawValue).localizedString(forLanguageCode: rawValue) ?? rawValue
    }

    var speechLocale: String {
        switch self {
        case .zh: "zh-CN"
        case .en: "en-US"
        case .ja: "ja-JP"
        case .ko: "ko-KR"
        case .fr: "fr-FR"
        case .de: "de-DE"
        case .es: "es-ES"
        case .pt: "pt-BR"
        case .it: "it-IT"
        case .ru: "ru-RU"
        case .hi: "hi-IN"
        case .id: "id-ID"
        case .vi: "vi-VN"
        }
    }

    var translationLanguage: Locale.Language {
        Locale.Language(identifier: self == .zh ? "zh-Hans" : rawValue)
    }
}

enum DisplayMode: String, CaseIterable, Identifiable {
    case bilingual = "双语", translation = "译文", original = "原文"
    var id: Self { self }
}

enum Credentials {
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.mtranslator.mac.openai",
         kSecAttrAccount as String: "OpenAI API Key"]
    }

    static var hasKey: Bool {
        SecItemCopyMatching(item as CFDictionary, nil) == errSecSuccess
    }

    static func read() throws -> String {
        var query = item
        query[kSecReturnData as String] = true
        var object: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &object)
        guard status == errSecSuccess, let data = object as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            throw Failure(status == errSecItemNotFound ? "请在设置中添加 OpenAI API 密钥。" :
                            "未获得钥匙串访问权限。请重新开始并在 macOS 弹窗中允许访问。")
        }
        return value
    }

    static func save(_ text: String) throws {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("sk-"), value.count >= 20, value.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else {
            throw Failure("请输入完整的 OpenAI API 密钥，应以 sk- 开头。")
        }
        let changes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(item as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = item.merging(changes) { _, new in new }
            attributes[kSecAttrLabel as String] = "Mtranslator · OpenAI"
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure("写入钥匙串失败（\(status)）。请解锁后重试。") }
    }

    static func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw Failure("无法删除本机密钥（\(status)）。")
        }
    }
}

struct Failure: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}
