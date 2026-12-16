import Foundation

@MainActor
protocol AudioSession: AnyObject {
    func submit(_ pcm: Data)
    func finish()
    func cancel()
}

extension TranslationSession: AudioSession {}

struct LocalPlan: Equatable {
    let engine: TranslationEngine
    let source: Language
    let target: Language
}

struct LocalPhrase: Equatable {
    let start: Int
    let end: Int
    let text: String
    let final: Bool

    func replacingText(_ text: String) -> Self {
        Self(start: start, end: end, text: text, final: final)
    }
}

enum LocalEvent: Equatable {
    case original(LocalPhrase), translation(LocalPhrase)
    case closed, failed(Failure)
}

enum ModelDownload: Equatable {
    case speech(Language)
    case translation(LocalPlan)
}

@MainActor
protocol LocalSession: AudioSession {
    var onEvent: (LocalEvent) -> Void { get set }
    func prepare(_ plan: LocalPlan, requestDownload: @MainActor (ModelDownload) async throws -> Void) async throws -> InputPCM
}

/// Keep the recognizer running while the translator is busy. Final results are
/// translated in order. Only the latest tentative revision is worth previewing.
@MainActor
final class LocalInterpreter {
    private let translate: (String) async throws -> String
    private let emit: (LocalEvent) -> Void
    private let previewInterval: Duration
    private var pending: [LocalPhrase] = []
    private var draft: LocalPhrase?
    private var preview: LocalPhrase?
    private var cached: (source: String, target: String)?
    private var throttle: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var closing = false
    private var stopped = false

    init(previewInterval: Duration, translate: @escaping (String) async throws -> String,
         emit: @escaping (LocalEvent) -> Void) {
        self.previewInterval = previewInterval
        self.translate = translate
        self.emit = emit
    }

    func receive(_ phrase: LocalPhrase, finalizedThrough: Int = 0) {
        guard !stopped, !closing else { return }
        // Speech may advance its finalization time without reissuing unchanged
        // text. Only commit a disjoint range; an overlap is a correction.
        if let draft, draft.start < phrase.start, draft.end <= min(phrase.start, finalizedThrough) {
            commitDraft()
        }
        publish(phrase)
    }

    private func publish(_ phrase: LocalPhrase) {
        guard !stopped, !phrase.text.isEmpty else { return }
        emit(.original(phrase))
        if phrase.final {
            throttle?.cancel()
            throttle = nil
            draft = nil
            preview = nil
            guard pending.count < 12 else {
                fail(Failure("本地翻译积压过多，已停止采集。请尝试 Apple 本地极速模式。"))
                return
            }
            pending.append(phrase)
            pump()
        } else {
            draft = phrase
            guard throttle == nil else { return }
            throttle = Task { [weak self, previewInterval] in
                do { try await Task.sleep(for: previewInterval) } catch { return }
                guard let self, !self.stopped, let current = self.draft else { return }
                self.throttle = nil
                guard current.text.count >= 4 else { return }
                self.preview = current
                self.pump()
            }
        }
    }

    func finish() {
        guard !stopped, !closing else { return }
        commitDraft()
        closing = true
        pump()
    }

    private func commitDraft() {
        guard let draft else { return }
        publish(LocalPhrase(start: draft.start, end: draft.end, text: draft.text, final: true))
    }

    func cancel() {
        stopped = true
        throttle?.cancel()
        worker?.cancel()
        pending.removeAll()
        preview = nil
        draft = nil
    }

    private func pump() {
        guard worker == nil, !stopped else { return }
        worker = Task { [weak self] in
            guard let self else { return }
            defer { self.worker = nil }
            while !self.stopped {
                let phrase: LocalPhrase
                if !self.pending.isEmpty {
                    phrase = self.pending.removeFirst()
                } else if let preview = self.preview {
                    self.preview = nil
                    phrase = preview
                } else {
                    if self.closing {
                        self.stopped = true
                        self.emit(.closed)
                    }
                    return
                }
                do {
                    let result: String
                    if let cached = self.cached, cached.source == phrase.text {
                        result = cached.target
                    } else {
                        result = try await self.translate(phrase.text).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !result.isEmpty else { throw Failure("本地翻译没有返回译文。") }
                        self.cached = (phrase.text, result)
                    }
                    guard !self.stopped else { return }
                    // A slow preview must not overwrite the next sentence.
                    if phrase.final || self.draft?.start == phrase.start {
                        self.emit(.translation(phrase.replacingText(result)))
                    }
                } catch {
                    if phrase.final && !self.stopped {
                        self.fail(error as? Failure ?? Failure("本地翻译失败，请检查语言包后重试。"))
                    }
                }
            }
        }
    }

    private func fail(_ error: Failure) {
        cancel()
        emit(.failed(error))
    }
}
