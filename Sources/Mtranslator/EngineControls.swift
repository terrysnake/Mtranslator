import Speech
import SwiftUI
import Translation

struct EngineMenu: View {
    @ObservedObject var studio: Studio
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Menu {
            ForEach(TranslationEngine.allCases) { engine in
                Button { studio.selectEngine(engine) } label: {
                    let name = engine.name + (engine.requirement.map { "（\($0)）" } ?? "")
                    if studio.engine == engine { Label(name, systemImage: "checkmark") }
                    else { Text(name) }
                }
                .disabled(engine.requirement != nil)
            }
        } label: {
            Label(studio.engine.name, systemImage: studio.engine.isLocal ? "laptopcomputer" : "cloud")
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 10).frame(height: 33)
        .background(Theme.accent(scheme).opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        .disabled(studio.active)
        .accessibilityLabel("翻译引擎，\(studio.engine.name)")
        .help(studio.active ? "停止翻译后可切换引擎" : studio.engine.hint)
    }
}

struct LanguageControls: View {
    @ObservedObject var studio: Studio
    @Environment(\.colorScheme) private var scheme
    @State private var supported: Set<Language>?

    var body: some View {
        HStack(spacing: 8) {
            if studio.engine.isLocal {
                languageMenu(source: true)
                Button { studio.selectSpoken(studio.target) } label: {
                    Image(systemName: "arrow.left.arrow.right").frame(width: 22, height: 28)
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .disabled(studio.active || !canTranscribe(studio.target))
                    .help("交换原文和译文语言").accessibilityLabel("交换语言")
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                    Text(studio.detected.map { "\($0) · 自动" } ?? "自动识别")
                        .lineLimit(1).font(.system(size: 14, weight: .medium))
                }.help("根据原文自动判断语种，短句可能识别不准。")
                Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            }
            languageMenu(source: false)
        }
        .task(id: studio.engine.isLocal) {
            guard studio.engine.isLocal, #available(macOS 26, *) else { return }
            let locales = await SpeechTranscriber.supportedLocales
            guard !Task.isCancelled, !locales.isEmpty else { return }
            supported = Set(locales.compactMap { Language(rawValue: $0.language.languageCode?.identifier ?? "") })
        }
    }

    private func canTranscribe(_ language: Language) -> Bool {
        supported?.contains(language) ?? true
    }

    private func languageMenu(source: Bool) -> some View {
        let selected = source ? studio.spoken : studio.target
        let title = source ? "原文语言" : "目标语言"
        return Menu {
            ForEach(Language.allCases) { language in
                let unavailable = source && !canTranscribe(language)
                Button {
                    if source { studio.selectSpoken(language) } else { studio.selectTarget(language) }
                } label: {
                    let label = language == .zh ? "中文" : language.name + "   " + language.nativeName
                    if language == selected { Label(label, systemImage: "checkmark") }
                    else { Text(unavailable ? label + "（暂不支持识别）" : label) }
                }.disabled(unavailable || (!source && studio.engine.isLocal && language == studio.spoken && !canTranscribe(studio.target)))
            }
        } label: {
            Text(selected.name).lineLimit(1)
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        .font(.system(size: 14, weight: .semibold))
        .frame(minWidth: 50, minHeight: 33).padding(.horizontal, 9)
        .background(source ? Color.primary.opacity(0.045) : Theme.indigo.opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 10))
        .disabled(studio.active)
        .help(studio.active ? "停止翻译后可更换\(title)" : "选择\(title)")
        .accessibilityLabel("\(title)，\(selected.name)")
    }
}

// Only a view-bound Apple session can present the system's language download
// sheet. The live session is created separately after installation succeeds.
@available(macOS 26, *)
struct ModelDownloadView: View {
    @ObservedObject var studio: Studio
    let request: Studio.DownloadRequest
    @State private var showConsent = false

    var body: some View {
        switch request.model {
        case .speech(let source):
            Color.clear.onAppear { showConsent = true }
                .alert("下载\(source.name)语音识别模型？", isPresented: $showConsent) {
                    Button("取消", role: .cancel) { studio.cancel() }
                    Button("下载并继续") { studio.resolveDownload(request.id, result: .success(())) }
                } message: {
                    Text("首次使用需要联网下载 Apple 语音模型。准备完成后才会开始\(studio.isSample ? "试译" : "采集音频")。")
                }
        case .translation(let plan):
            Color.clear.translationTask(configuration(plan)) { session in
                do {
                    try await session.prepareTranslation()
                    studio.resolveDownload(request.id, result: .success(()))
                } catch {
                    studio.resolveDownload(request.id, result: .failure(Failure("未完成翻译语言包下载。请联网后重试，或在系统设置的“语言与地区”中手动下载。")))
                }
            }
        }
    }

    private func configuration(_ plan: LocalPlan) -> TranslationSession.Configuration {
        var config = TranslationSession.Configuration(source: plan.source.translationLanguage,
                                                      target: plan.target.translationLanguage)
        if #available(macOS 26.4, *) { config.preferredStrategy = plan.strategy }
        return config
    }
}
