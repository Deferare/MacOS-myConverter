import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreSpotlight
import Foundation
import ImageIO
import NaturalLanguage
import Observation
import UniformTypeIdentifiers

// MARK: - Studio Suggestion Prompt

struct StudioSuggestionItem: Identifiable, Hashable, Sendable {
    let id: String
    let prompt: String
    let siriHint: String
}

// MARK: - Studio Image Filter Style

nonisolated enum StudioImageFilterStyle: String, Sendable {
    case mono
    case vivid
    case warm
    case sepia
    case autoEnhance
    case blur
    case sharpen

    var displayLabel: String {
        switch self {
        case .mono: String(localized: "Black & White")
        case .vivid: String(localized: "Vivid Color")
        case .warm: String(localized: "Warm Tone")
        case .sepia: String(localized: "Sepia Tone")
        case .autoEnhance: String(localized: "Auto Enhance")
        case .blur: String(localized: "Soft Blur")
        case .sharpen: String(localized: "Sharpen")
        }
    }
}

// MARK: - Studio Execution Result

struct StudioOutputFile: Identifiable, Hashable, Sendable {
    let id = UUID()
    let url: URL
    let filename: String
    let sizeBytes: Int64?
    let fileExtension: String
}

nonisolated enum StudioExecutionPhase: String, Sendable, Equatable {
    case understanding
    case planning
    case inspecting
    case executing
    case synthesizing
    case completed

    var symbolName: String {
        switch self {
        case .understanding: "sparkles"
        case .planning: "list.bullet.indent"
        case .inspecting: "doc.text.magnifyingglass"
        case .executing: "gearshape.2.fill"
        case .synthesizing: "text.bubble.fill"
        case .completed: "checkmark.circle.fill"
        }
    }

    var displayTitle: String {
        switch self {
        case .understanding: String(localized: "Understanding")
        case .planning: String(localized: "Planning")
        case .inspecting: String(localized: "Analyzing Files")
        case .executing: String(localized: "Working")
        case .synthesizing: String(localized: "Finalizing")
        case .completed: String(localized: "Completed")
        }
    }
}

struct StudioLiveStep: Identifiable, Hashable, Sendable {
    let id = UUID()
    let label: String
    let detail: String
    let systemImage: String
    let durationSeconds: Double?
    let outputCount: Int
    var outputURLs: [URL] = []
}

struct StudioExecutionResult: Identifiable, Sendable {
    let id = UUID()
    let summary: String
    let actionLabel: String
    let systemImage: String
    let textOutput: String?
    let outputFiles: [StudioOutputFile]
    let completedAt: Date
    var executedSteps: [String] = []
    var stepTrace: [StudioLiveStep] = []
    var totalDurationSeconds: Double? = nil
    var sourcePrompt: String? = nil
    var inputTotalBytes: Int64? = nil

    var totalOutputBytes: Int64? {
        let sizes = outputFiles.compactMap(\.sizeBytes)
        guard !sizes.isEmpty else { return nil }
        return sizes.reduce(0, +)
    }

    /// Percentage size change compared to total input bytes (negative means smaller / saved).
    var sizeDeltaPercentage: Int? {
        guard let inputBytes = inputTotalBytes, inputBytes > 0,
              let outputBytes = totalOutputBytes, outputBytes > 0 else {
            return nil
        }
        let ratio = (Double(outputBytes) - Double(inputBytes)) / Double(inputBytes)
        let percent = Int((ratio * 100).rounded())
        return percent == 0 ? nil : percent
    }
}

// MARK: - Studio Workspace ViewModel (Shared Across macOS, iPadOS, and iPhone)

@MainActor
@Observable
final class StudioWorkspaceModel {
    var attachedURLs: [URL] = []
    var promptText: String = ""
    var isRunning: Bool = false
    var showsSuggestions: Bool = true
    var hasExecutedInSession: Bool = false
    var statusMessage: String?
    var livePlanSummary: String?
    var livePlannedSteps: [String] = []
    var streamingTextOutput: String = ""
    var executionStartedAt: Date?
    var executionPhase: StudioExecutionPhase = .understanding
    var executionProgress: Double = 0
    var activeStepSymbol: String = "sparkles"
    var activeStepStartedAt: Date?
    var liveExecutedSteps: [String] = []
    var liveStepTrace: [StudioLiveStep] = []
    var errorMessage: String?
    var latestResult: StudioExecutionResult?
    var lastExecutedPrompt: String?
    var resultHistory: [StudioExecutionResult] = []
    var pinnedPrompts: [String] = StudioWorkspaceModel.savedPinnedPrompts()
    var recentExecutedPrompts: [String] = StudioWorkspaceModel.savedRecentPrompts()
    var aiInitialSuggestions: [StudioSuggestionItem] = []
    var aiLiveTypingSuggestions: [StudioSuggestionItem] = []
    var liveTypingQueryKey: String = ""
    @ObservationIgnored private var aiLiveTypingCache: [String: [StudioSuggestionItem]] = [:]
    @ObservationIgnored private var cachedMatchingKey: String = ""
    @ObservationIgnored private var cachedMatchingResults: [StudioSuggestionItem] = []
    @ObservationIgnored private var previousPromptQuery: String = ""
    @ObservationIgnored private var didBacktrackQuery: Bool = false
    @ObservationIgnored private var cachedHighlightQuery: String = ""
    @ObservationIgnored private var cachedHighlightTokens: [String] = []
    var aiFollowUpPrompts: [String] = []
    var attachedFileSignals: StudioAttachmentSignals = StudioAttachmentSignals()
    var suggestionRotationSeed: Int = 0
    var sentenceEmbeddingRevision: Int = 0
    var isImportingFiles: Bool = false
    var isImportingPhotos: Bool = false
    var isEnhancingPrompt: Bool = false
    var fileToExport: URL?

    var executionProgressPercentage: Int {
        let clamped = executionProgress.isFinite ? min(max(executionProgress, 0), 1) : 0
        return max(0, min(Int((clamped * 100).rounded()), 100))
    }

    var estimatedTotalSteps: Int {
        max(livePlannedSteps.count, liveStepTrace.count + (isRunning ? 1 : 0), 1)
    }

    var liveIntermediateOutputURLs: [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for step in liveStepTrace {
            for url in step.outputURLs {
                let key = url.standardizedFileURL.path(percentEncoded: false)
                if seen.insert(key).inserted {
                    urls.append(url)
                }
            }
        }
        return urls
    }

    /// Primary Studio file exposed to Siri Onscreen Awareness (`NSUserActivity.appEntityIdentifier`).
    var primaryOnscreenFileEntity: StudioWorkspaceFileEntity? {
        if let firstOut = latestResult?.outputFiles.first {
            return StudioWorkspaceFileEntity(url: firstOut.url, isGeneratedOutput: true)
        }
        if let firstAttached = attachedURLs.first {
            return StudioWorkspaceFileEntity(url: firstAttached, isGeneratedOutput: false)
        }
        return nil
    }

    private func syncSpotlightStudioFiles() {
        let outputURLs = latestResult?.outputFiles.map(\.url) ?? []
        StudioSpotlightFileIndexer.syncStudioFiles(attachedURLs: attachedURLs, outputURLs: outputURLs)
    }

    private nonisolated static let pinnedPromptsStorageKey = "StudioPinnedPromptsV1"
    private nonisolated static let recentPromptsStorageKey = "StudioRecentExecutedPromptsV1"
    private nonisolated static let categoryAffinityStorageKey = "StudioCategoryAffinityV1"
    private nonisolated static let intentAffinityStorageKey = "StudioIntentAffinityV1"
    private nonisolated static let intentAffinityEMAV2StorageKey = "StudioIntentAffinityEMAV2"
    private nonisolated static let intentTransitionsV2StorageKey = "StudioIntentTransitionsV2"
    private nonisolated static let transitionAffinityStorageKey = "StudioPromptTransitionsV1"
    private nonisolated static let affinityHalfLifeDays: Double = 14.0

    nonisolated static func savedPinnedPrompts() -> [String] {
        UserDefaults.standard.stringArray(forKey: pinnedPromptsStorageKey) ?? []
    }

    nonisolated static func savedRecentPrompts() -> [String] {
        UserDefaults.standard.stringArray(forKey: recentPromptsStorageKey) ?? []
    }

    private static var cachedCategoryAffinityMap: [String: Int]? = nil
    private static var cachedDecayedIntentWeightsMap: [String: Double]? = nil
    private static var cachedIntentTransitionsMap: [String: [String: Double]]? = nil
    private static var cachedPromptTransitionsMap: [String: [String]]? = nil

    private static func invalidateAffinityCaches() {
        cachedCategoryAffinityMap = nil
        cachedDecayedIntentWeightsMap = nil
        cachedIntentTransitionsMap = nil
        cachedPromptTransitionsMap = nil
    }

    static func savedCategoryAffinity() -> [String: Int] {
        if let cached = cachedCategoryAffinityMap { return cached }
        let loaded = UserDefaults.standard.dictionary(forKey: categoryAffinityStorageKey) as? [String: Int] ?? [:]
        cachedCategoryAffinityMap = loaded
        return loaded
    }

    nonisolated static func savedIntentAffinity() -> [String: Int] {
        UserDefaults.standard.dictionary(forKey: intentAffinityStorageKey) as? [String: Int] ?? [:]
    }

    /// Time-decayed exponential moving average weights for fine-grained intents (14-day half-life)
    /// so recent workflows naturally outrank stale habits from weeks ago.
    static func decayedIntentAffinityWeights(now: Date = .now) -> [String: Double] {
        if let cached = cachedDecayedIntentWeightsMap { return cached }
        guard let stored = UserDefaults.standard.dictionary(forKey: intentAffinityEMAV2StorageKey) as? [String: [String: Double]] else {
            let fallback = savedIntentAffinity().mapValues { Double($0) }
            cachedDecayedIntentWeightsMap = fallback
            return fallback
        }
        let nowTs = now.timeIntervalSince1970
        var resolved: [String: Double] = [:]
        for (key, payload) in stored {
            let weight = payload["w"] ?? 0
            let updatedTs = payload["t"] ?? nowTs
            let elapsedDays = max(0, (nowTs - updatedTs) / 86_400.0)
            let decayed = weight * pow(0.5, elapsedDays / affinityHalfLifeDays)
            if decayed >= 0.15 {
                resolved[key] = decayed
            }
        }
        cachedDecayedIntentWeightsMap = resolved
        return resolved
    }

    /// Weighted cross-language intent-to-intent Markov transitions (`prevIntent -> [nextIntent: weight]`).
    static func savedIntentTransitions() -> [String: [String: Double]] {
        if let cached = cachedIntentTransitionsMap { return cached }
        let loaded = UserDefaults.standard.dictionary(forKey: intentTransitionsV2StorageKey) as? [String: [String: Double]] ?? [:]
        cachedIntentTransitionsMap = loaded
        return loaded
    }

    static func savedPromptTransitions() -> [String: [String]] {
        if let cached = cachedPromptTransitionsMap { return cached }
        let loaded = UserDefaults.standard.dictionary(forKey: transitionAffinityStorageKey) as? [String: [String]] ?? [:]
        cachedPromptTransitionsMap = loaded
        return loaded
    }

    /// Classifies a prompt into a fine-grained semantic intent bucket for per-media personalization.
    private nonisolated static func inferredIntentKey(from prompt: String) -> String {
        let lower = prompt.lowercased()
        if lower.contains("usdz") || lower.contains("ar model") || lower.contains("ar 모델") || lower.contains("3d 모델") || lower.contains("3dモデル") || lower.contains("3d模型") || lower.contains("modèle 3d") || lower.contains("modelo 3d") || lower.contains("3d-modell") { return "spatial3DUSDZ" }
        if lower.contains("midi") || lower.contains(".mid") || lower.contains("미디") || lower.contains("악보") || lower.contains("멜로디 추출") || lower.contains("ピアノロール") || lower.contains("楽譜") || lower.contains("扒谱") || lower.contains("樂譜") {
            if lower.contains("render") || lower.contains("audio") || lower.contains(".m4a") || lower.contains("오디오로") || lower.contains("연주") || lower.contains("合成") {
                return "midiToAudio"
            }
            return "audioToMIDI"
        }
        if lower.contains("stem") || lower.contains("karaoke") || lower.contains("vocal") && (lower.contains("separat") || lower.contains("remov") || lower.contains("isolat") || lower.contains("extract")) || lower.contains("보컬 분리") || lower.contains("보컬 제거") || lower.contains("반주") || lower.contains("mr 추출") || lower.contains("mr 제거") || lower.contains("カラオケ") || lower.contains("ボーカル分離") || lower.contains("伴奏") || lower.contains("人声分离") || lower.contains("人聲分離") { return "separateStems" }
        if lower.contains("spatial") && (lower.contains("audio") || lower.contains("8d") || lower.contains("binaural") || lower.contains("3d")) || lower.contains("8d") || lower.contains("공간 음향") || lower.contains("공간음향") || lower.contains("입체 음향") || lower.contains("立体音響") || lower.contains("空间音频") || lower.contains("空間音訊") { return "spatial3DAudio" }
        if lower.contains("wipe") && (lower.contains("before") || lower.contains("after") || lower.contains("비포") || lower.contains("와이프")) { return "beforeAfterWipe" }
        if lower.contains("depth-parallax") || lower.contains("parallax video") || lower.contains("2.5d") || lower.contains("bring this photo to life") || lower.contains("입체 영상") || lower.contains("깊이 패럴랙스") || lower.contains("움직이는 사진") || lower.contains("立体動画") || lower.contains("视差视频") || lower.contains("視差影片") { return "depthParallaxVideo" }
        if lower.contains("specimen") || lower.contains("typeface") || lower.contains("font") && (lower.contains("kit") || lower.contains("glyph") || lower.contains("preview") || lower.contains("inspect")) || lower.contains("폰트 시편") || lower.contains("서체 견본") || lower.contains("フォント見本") || lower.contains("字体样本") || lower.contains("字體樣本") { return "fontSpecimen" }
        if lower.contains("research matrix") || lower.contains("citation matrix") || lower.contains("conflict") && lower.contains("document") || lower.contains("교차 검증") || lower.contains("교차 분석") || lower.contains("리서치 매트릭스") || lower.contains("모순 분석") || lower.contains("クロスチェック") || lower.contains("交叉验证") || lower.contains("交叉驗證") { return "researchMatrix" }
        if lower.contains("ahap") || lower.contains("haptic") || lower.contains("tactile") || lower.contains("진동 패턴") || lower.contains("햅틱") || lower.contains("触覚") || lower.contains("触感") || lower.contains("觸感") || lower.contains("haptisch") || lower.contains("haptique") || lower.contains("háptic") { return "audioToHaptics" }
        if lower.contains("dynamic wallpaper") || lower.contains("light/dark") && lower.contains("wallpaper") || lower.contains("appearance wallpaper") || lower.contains("다이나믹 배경") || lower.contains("다이내믹 배경") || lower.contains("라이트/다크 배경") || lower.contains("ダイナミック壁紙") || lower.contains("动态壁纸") || lower.contains("動態桌布") { return "dynamicWallpaper" }
        if lower.contains("body pose") || lower.contains("biomechanic") || lower.contains("skeleton") || lower.contains("joint angle") || lower.contains("자세 분석") || lower.contains("스켈레톤") || lower.contains("관절 각도") || lower.contains("폼 체크") || lower.contains("姿勢分析") || lower.contains("姿态分析") || lower.contains("姿態分析") { return "bodyPoseHUD" }
        if lower.contains("lyric video") || lower.contains("kinetic lyric") || lower.contains("synced lyric") && lower.contains("video") || lower.contains("가사 영상") || lower.contains("리릭 비디오") || lower.contains("歌詞動画") || lower.contains("歌词视频") || lower.contains("歌詞影片") { return "lyricVideo" }
        if lower.contains(".lrc") || lower.contains("lrc lyric") || lower.contains("싱크 가사") || lower.contains("lrc 변환") || lower.contains("歌詞ファイル") { return "convertLRC" }
        if lower.contains("lo-fi") || lower.contains("lofi") || lower.contains("slowed") || lower.contains("nightcore") || lower.contains("mastering") || lower.contains("studio master") || lower.contains("broadcast radio") || lower.contains("로파이") || lower.contains("슬로우") || lower.contains("나이트코어") || lower.contains("마스터링") || lower.contains("マスタリング") || lower.contains("母带") { return "audioMastering" }
        if lower.contains("sqlite") || lower.contains(".db") && (lower.contains("table") || lower.contains("explor") || lower.contains("schema") || lower.contains("csv") || lower.contains("json")) || lower.contains("데이터베이스 탐색") || lower.contains("스키마") || lower.contains("データベース") || lower.contains("数据库") { return "sqliteExplorer" }
        if lower.contains(".ase") || lower.contains("adobe swatch") || lower.contains("swatch palette") || lower.contains("스와치") || lower.contains("ase 팔레트") || lower.contains("スウォッチ") || lower.contains("色板") { return "colorSwatchASE" }
        if lower.contains("camera raw") || lower.contains("develop raw") || lower.contains("raw 현상") || lower.contains("로우 현상") || lower.contains("현상") && (lower.contains("raw") || lower.contains("dng") || lower.contains("p3")) || lower.contains("raw現像") || lower.contains("raw冲洗") || lower.contains("ciraw") { return "developRAW" }
        if lower.contains("pkpass") || lower.contains("wallet pass") || lower.contains("boarding pass") || lower.contains("애플 월렛") || lower.contains("월렛 패스") || lower.contains("탑승권") || lower.contains("보딩패스") || lower.contains("ウォレット") || lower.contains("搭乗券") || lower.contains("钱包通行证") || lower.contains("登机牌") { return "walletPass" }
        if lower.contains("musicxml") || lower.contains(".mxl") || lower.contains("sheet music") || lower.contains("engraved score") || lower.contains("악보") || lower.contains("오선지") || lower.contains("楽譜") || lower.contains("五線譜") || lower.contains("乐谱") || lower.contains("partitura") || lower.contains("partition") { return "musicXML" }
        if lower.contains("anki") || lower.contains(".apkg") || lower.contains("spaced repetition") || lower.contains("spaced-repetition") || lower.contains("안키") || lower.contains("암기 덱") || lower.contains("암기카드") || lower.contains("暗記デッキ") || lower.contains("闪卡") || lower.contains("閃卡") { return "ankiDeck" }
        if lower.contains("long exposure") || lower.contains("long-exposure") || lower.contains("light trail") || lower.contains("star trail") || lower.contains("chrono") || lower.contains("stroboscopic") || lower.contains("장노출") || lower.contains("빛 궤적") || lower.contains("빛궤적") || lower.contains("잔상") || lower.contains("연속 동작") || lower.contains("長時間露光") || lower.contains("长曝光") || lower.contains("光轨") { return "longExposure" }
        if lower.contains(".diff") || lower.contains(".patch") || lower.contains("unified diff") || lower.contains("git diff") || lower.contains("패치 파일") || lower.contains("디프") || lower.contains("差分パッチ") { return "unifiedDiff" }
        if lower.contains("xcstrings") || lower.contains("string catalog") || lower.contains("localization audit") || lower.contains("번역 누락") || lower.contains("로컬라이징 감사") || lower.contains("未翻訳") || lower.contains("未翻译") { return "stringCatalogAudit" }
        if lower.contains(".plist") || lower.contains("property list") || lower.contains("bplist") || lower.contains("프로퍼티 리스트") { return "plistStudio" }
        if lower.contains(".xlsx") || lower.contains("excel") || lower.contains("workbook") || lower.contains("엑셀") || lower.contains("エクセル") || lower.contains("工作簿") { return "excelXLSX" }
        if lower.contains(".docx") || lower.contains("word doc") || lower.contains("워드 문서") || lower.contains("워드 변환") || lower.contains("ワード") { return "wordDOCX" }
        if lower.contains(".myvault") || lower.contains("aes-256") || lower.contains("vault") || lower.contains("encrypt") || lower.contains("decrypt") || lower.contains("암호화") || lower.contains("복호화") || lower.contains("볼트") || lower.contains("暗号化") || lower.contains("加密") { return "encryptedVault" }
        if lower.contains("invisible") && (lower.contains("seal") || lower.contains("watermark")) || lower.contains("steganograph") || lower.contains("provenance seal") || lower.contains("비가시") || lower.contains("숨겨진 워터마크") || lower.contains("不可視") || lower.contains("隐形水印") { return "invisibleSeal" }
        if lower.contains("x.509") || lower.contains("x509") || lower.contains(".pem") || lower.contains(".cer") || lower.contains(".crt") || lower.contains(".der") || lower.contains("ssl") || lower.contains("tls") && lower.contains("cert") || lower.contains("인증서") || lower.contains("証明書") || lower.contains("证书") || lower.contains("證書") { return "x509Cert" }
        if lower.contains("ipynb") || lower.contains("jupyter") || lower.contains("주피터") || lower.contains("eda notebook") { return "jupyterNotebook" }
        if lower.contains(".eml") || lower.contains("rfc 5322") || (lower.contains("email") || lower.contains("이메일")) && (lower.contains("extract attachment") || lower.contains("첨부파일 추출") || lower.contains("spf") || lower.contains("dkim")) { return "emailEML" }
        if lower.contains("spectrogram") || lower.contains("lossless check") || lower.contains("brickwall") || lower.contains("fake flac") || lower.contains("스펙트로그램") || lower.contains("무손실 검증") || lower.contains("スペクトログラム") || lower.contains("频谱图") || lower.contains("頻譜圖") { return "audioSpectrogram" }
        if lower.contains(".cbz") || lower.contains("comic") && (lower.contains("archive") || lower.contains("book") || lower.contains("manga")) || lower.contains("만화책") || lower.contains("코믹") || lower.contains("漫画アーカイブ") { return "comicCBZ" }
        if lower.contains("mermaid") || lower.contains(".mmd") || lower.contains("flowchart") || lower.contains("sequence diagram") || lower.contains("머메이드") || lower.contains("플로우차트") || lower.contains("순서도") || lower.contains("시퀀스 다이어그램") || lower.contains("フローチャート") || lower.contains("流程图") || lower.contains("流程圖") { return "mermaidDiagram" }
        if (lower.contains("yaml") || lower.contains("yml") || lower.contains("toml")) && (lower.contains("json") || lower.contains("yaml") || lower.contains("toml") || lower.contains("convert") || lower.contains("변환")) { return "configTranscode" }
        if lower.contains(".pptx") || lower.contains("powerpoint") || lower.contains("keynote deck") || lower.contains("파워포인트") || lower.contains("프레젠테이션") || lower.contains("슬라이드 덱") || lower.contains("パワポ") || lower.contains("演示文稿") || lower.contains("簡報") { return "presentationPPTX" }
        if lower.contains("chordpro") || lower.contains(".cho") || lower.contains("lead sheet") || lower.contains("guitar chord") || lower.contains("fretboard") || lower.contains("코드 악보") || lower.contains("기타 코드") || lower.contains("ギターコード") || lower.contains("和弦谱") { return "chordProSheet" }
        if lower.contains(".opml") || lower.contains("opml") || lower.contains("mindnode") || lower.contains("xmind") || lower.contains("마인드맵") || lower.contains("マインドマップ") || lower.contains("思维导图") || lower.contains("心智圖") { return "mindMapOPML" }
        if lower.contains("bibtex") || lower.contains(".bib") || lower.contains(".ris") || lower.contains("citation") || lower.contains("bibliography") || lower.contains("참고문헌") || lower.contains("인용") || lower.contains("参考文献") { return "bibliographyBib" }
        if lower.contains(".har") || lower.contains("http archive") || lower.contains("sanitize har") || lower.contains("waterfall") || lower.contains("네트워크 트레이스") { return "harTraceLab" }
        if lower.contains(".icc") || lower.contains(".icm") || lower.contains("icc profile") || lower.contains("colorsync") || lower.contains("cie 1931") || lower.contains("색역") || lower.contains("컬러 프로파일") || lower.contains("色域") { return "iccProfileLab" }
        if lower.contains("latex") || lower.contains(".tex") || lower.contains("레이텍") || lower.contains("수식 문서") { return "latexPaper" }
        if lower.contains(".rss") || lower.contains(".atom") || lower.contains("rss feed") || lower.contains("podcast feed") || lower.contains("팟캐스트 피드") || lower.contains("rss 피드") { return "rssFeedStudio" }
        if lower.contains(".stl") || lower.contains("lithophane") || lower.contains("3d relief") || lower.contains("3d print") || lower.contains("리소페인") || lower.contains("3d 부조") || lower.contains("3d 프린팅") || lower.contains("浮雕") { return "stlReliefSculpt" }
        if lower.contains(".svg") || lower.contains("vectorize") || lower.contains("scalable svg") || lower.contains("벡터화") || lower.contains("svg 변환") || lower.contains("ベクター") || lower.contains("矢量") || lower.contains("向量") || lower.contains("vektorisier") || lower.contains("vectoriz") || lower.contains("vectoris") || lower.contains("vettorial") { return "vectorizeSVG" }
        if lower.contains(".epub") || lower.contains("epub") || lower.contains("apple books") || lower.contains("ebook") || lower.contains("전자책") || lower.contains("이북") || lower.contains("電子書籍") || lower.contains("电子书") || lower.contains("電子書") || lower.contains("libro electrónico") || lower.contains("livre numérique") { return "publishEPUB" }
        if lower.contains("apply") && (lower.contains("lut") || lower.contains(".cube")) || lower.contains("transfer") && lower.contains("color grade") || lower.contains("lut 적용") || lower.contains("색감 이식") || lower.contains("색감 적용") { return "applyColorLUT" }
        if lower.contains(".cube") || lower.contains("3d lut") || lower.contains("color dna") || lower.contains("film lut") || lower.contains("컬러 lut") || lower.contains("색감 lut") || lower.contains("색감 추출") || lower.contains("3d-lut") || lower.contains("ルック") { return "extractColorLUT" }
        if lower.contains("beat-synced") || lower.contains("bpm") || lower.contains("fft") || lower.contains("spectrum visualizer") || lower.contains("비트 싱크") || lower.contains("비트 비주얼라이저") || lower.contains("스펙트럼 영상") || lower.contains("ビートビジュアライザー") || lower.contains("节拍可视化") || lower.contains("節拍視覺化") { return "beatVisualizer" }
        if lower.contains("kanban") || lower.contains("action board") || lower.contains("sprint board") || lower.contains("칸반") || lower.contains("액션 보드") || lower.contains("스프린트 보드") || lower.contains("カンバン") || lower.contains("看板") { return "kanbanBoard" }
        if lower.contains("two-host") || lower.contains("2-host") || lower.contains("podcast discussion") || lower.contains("두 명") || lower.contains("대화형 팟캐스트") || lower.contains("対談ポッドキャスト") || lower.contains("双人播客") || lower.contains("雙人播客") || lower.contains("zwei moderatoren") || lower.contains("dos presentadores") || lower.contains("deux animateurs") || lower.contains("due conduttori") || lower.contains("dois apresentadores") { return "twoHostPodcast" }
        if lower.contains("gpx") || lower.contains("gps route") || lower.contains("geo route") || lower.contains("경로 지도") || lower.contains("gps 경로") || lower.contains("ルートマップ") || lower.contains("gps路线") || lower.contains("gps路線") || lower.contains("gps-route") || lower.contains("ruta gps") || lower.contains("itinéraire gps") || lower.contains("percorso gps") || lower.contains("rota gps") { return "geoRouteGPX" }
        if lower.contains("architecture blueprint") || lower.contains("code architecture") || lower.contains("코드 아키텍처") || lower.contains("아키텍처 청사진") || lower.contains("アーキテクチャ図") || lower.contains("代码架构") || lower.contains("程式碼架構") || lower.contains("code-architektur") || lower.contains("arquitectura de código") || lower.contains("architecture du code") || lower.contains("architettura del codice") || lower.contains("arquitetura de código") { return "codeArchitecture" }
        if lower.contains("travel") && (lower.contains("journal") || lower.contains("map")) || lower.contains("여행 저널") || lower.contains("여행 지도") || lower.contains("旅行ジャーナル") || lower.contains("旅行日志") || lower.contains("旅行日誌") { return "travelJournal" }
        if lower.contains("color system") || lower.contains("style guide") || lower.contains("브랜드 컬러") || lower.contains("스타일 가이드") { return "brandColorSystem" }
        if lower.contains("show notes") || lower.contains("쇼노트") || lower.contains("방송 노트") { return "podcastShowNotes" }
        if lower.contains("expense ledger") || lower.contains("지출 장부") || lower.contains("경비 장부") || lower.contains("가계부") { return "expenseLedger" }
        if lower.contains("audiogram") || lower.contains("오디오그램") || lower.contains("명언 영상") { return "audiogramVideo" }
        if lower.contains("data dashboard") || lower.contains("데이터 대시보드") || lower.contains("인터랙티브 대시보드") { return "dataDashboard" }
        if lower.contains("bilingual") || lower.contains("이중 자막") || lower.contains("이중자막") || lower.contains("dual subtitle") { return "bilingualSubtitles" }
        if lower.contains("structured json") || lower.contains("clean json") || lower.contains("구조화 json") { return "extractStructuredJSON" }
        if lower.contains("chapter") || lower.contains("챕터") || lower.contains("チャプター") { return "mediaChapters" }
        if lower.contains("studio-lit") || lower.contains("studio backdrop") || lower.contains("스튜디오 배경") || lower.contains("조명 배경") { return "studioBackdrop" }
        if lower.contains("color pop") || lower.contains("monochrome background") || lower.contains("컬러 팝") || lower.contains("배경만 흑백") { return "colorPop" }
        if lower.contains("audit") || lower.contains("risk") || lower.contains("리스크") || lower.contains("위험 조항") { return "auditDocument" }
        if lower.contains("compare these documents") || lower.contains("highlight key differences") || lower.contains("문서 비교") || lower.contains("차이점 비교") { return "compareDocuments" }
        if lower.contains("image playground") || lower.contains("이미지 플레이그라운드") || lower.contains("artwork") || lower.contains("일러스트") || lower.contains("재창작") { return "imagePlayground" }
        if lower.contains("structured markdown") || lower.contains("구조화 마크다운") || (lower.contains("markdown") && lower.contains("document")) { return "docToMarkdown" }
        if lower.contains("content tag") || lower.contains("주제 태그") || lower.contains("자동 태그") || lower.contains("semantic tag") || lower.contains("키워드 태그") { return "contentTagging" }
        if lower.contains("separate subject") || lower.contains("개별 분리") || lower.contains("피사체 분리") { return "separateSubjects" }
        if lower.contains("loudness") || lower.contains("lufs") || lower.contains("spectrum") || lower.contains("라우드니스") || lower.contains("스펙트럼") { return "audioSpectrum" }
        if lower.contains("margin") || lower.contains("여백") { return "trimMargins" }
        if lower.contains("voice clarity") || lower.contains("음성 선명") || lower.contains("목소리") { return "enhanceVoice" }
        if lower.contains("quality") || lower.contains("aesthetics") || lower.contains("품질") || lower.contains("미적") { return "photoQuality" }
        if lower.contains("background") || lower.contains("배경") || lower.contains("누끼") || lower.contains("背景") || lower.contains("hintergrund") || lower.contains("fondo") || lower.contains("arrière-plan") || lower.contains("sfondo") || lower.contains("fundo") { return "removeBg" }
        if lower.contains("subtitle") || lower.contains("srt") || lower.contains("자막") || lower.contains("字幕") || lower.contains("untertitel") || lower.contains("sous-titr") || lower.contains("subtítul") || lower.contains("sottotitol") || lower.contains("legenda") { return "subtitle" }
        if lower.contains("reframe") || lower.contains("9:16") || lower.contains("리프레임") || lower.contains("쇼츠") || lower.contains("縦動画") || lower.contains("竖屏") || lower.contains("豎屏") { return "reframe" }
        if lower.contains("compress") || lower.contains("mb") || lower.contains("압축") || lower.contains("용량") || lower.contains("圧縮") || lower.contains("压缩") || lower.contains("壓縮") || lower.contains("komprim") || lower.contains("comprim") { return "compress" }
        if lower.contains("privacy") || lower.contains("exif") || lower.contains("gps") || lower.contains("mosaic") || lower.contains("redact") || lower.contains("개인정보") || lower.contains("모자이크") || lower.contains("プライバシー") || lower.contains("隐私") || lower.contains("隱私") || lower.contains("datenschutz") || lower.contains("privacidad") || lower.contains("confidentialité") || lower.contains("privacidade") { return "privacy" }
        if lower.contains("summarize") || lower.contains("요약") || lower.contains("핵심") || lower.contains("要約") || lower.contains("摘要") || lower.contains("总结") || lower.contains("總結") || lower.contains("zusammenfass") || lower.contains("resum") || lower.contains("résum") || lower.contains("riassum") { return "summarize" }
        if lower.contains("translate") || lower.contains("번역") || lower.contains("翻訳") || lower.contains("翻译") || lower.contains("翻譯") || lower.contains("übersetz") || lower.contains("traduc") || lower.contains("tradui") || lower.contains("tradur") || lower.contains("traduz") { return "translate" }
        if lower.contains("ocr") || lower.contains("searchable") || lower.contains("텍스트") { return "ocr" }
        if lower.contains("transcribe") || lower.contains("meeting") || lower.contains("전사") || lower.contains("회의") { return "transcribe" }
        if lower.contains("enhance") || lower.contains("upscale") || lower.contains("horizon") || lower.contains("보정") || lower.contains("업스케일") { return "enhance" }
        if lower.contains("slide") || lower.contains("carousel") || lower.contains("슬라이드") || lower.contains("카드뉴스") { return "slides" }
        if lower.contains("pdf") { return "pdf" }
        if lower.contains("webp") || lower.contains("avif") || lower.contains("mp4") || lower.contains("mp3") || lower.contains("flac") { return "convert" }
        return "workflow"
    }

    func recordRecentExecutedPrompt(_ prompt: String, actionLabel: String? = nil, previousActionLabel: String? = nil) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentExecutedPrompts.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        recentExecutedPrompts.insert(trimmed, at: 0)
        if recentExecutedPrompts.count > 12 {
            recentExecutedPrompts = Array(recentExecutedPrompts.prefix(12))
        }
        UserDefaults.standard.set(recentExecutedPrompts, forKey: Self.recentPromptsStorageKey)

        // Combine prompt and canonical actionLabel so category/intent learning works across all 10 languages
        let lower = "\(trimmed) \(actionLabel ?? "")".lowercased()
        let inferredCategory: StudioSuggestionCategory = {
            if lower.contains("privacy") || lower.contains("exif") || lower.contains("gps") || lower.contains("blur face") || lower.contains("redact") || lower.contains("lock") || lower.contains("개인정보") || lower.contains("모자이크") || lower.contains("위치") || lower.contains("잠금") || lower.contains("プライバシー") || lower.contains("隐私") || lower.contains("隱私") {
                return .privacy
            }
            if lower.contains("summarize") || lower.contains("translate") || lower.contains("ocr") || lower.contains("transcribe") || lower.contains("subtitle") || lower.contains("quality") || lower.contains("요약") || lower.contains("번역") || lower.contains("전사") || lower.contains("자막") || lower.contains("추출") || lower.contains("품질") || lower.contains("要約") || lower.contains("翻訳") || lower.contains("字幕") || lower.contains("摘要") || lower.contains("翻译") || lower.contains("翻譯") {
                return .intelligence
            }
            if lower.contains("reframe") || lower.contains("bokeh") || lower.contains("enhance") || lower.contains("slide") || lower.contains("poster") || lower.contains("mockup") || lower.contains("sticker") || lower.contains("collage") || lower.contains("보정") || lower.contains("스티커") || lower.contains("슬라이드") || lower.contains("리프레임") || lower.contains("목업") || lower.contains("補正") || lower.contains("スライド") {
                return .creative
            }
            if lower.contains("compress") || lower.contains("convert") || lower.contains("webp") || lower.contains("mp4") || lower.contains("mp3") || lower.contains("flac") || lower.contains("gif") || lower.contains("upscale") || lower.contains("압축") || lower.contains("변환") || lower.contains("업스케일") || lower.contains("圧縮") || lower.contains("変換") || lower.contains("压缩") || lower.contains("壓縮") {
                return .conversion
            }
            return .workflow
        }()
        var affinity = StudioWorkspaceModel.savedCategoryAffinity()
        let mediaScope = currentMediaAffinityScope
        let scopedKey = "\(mediaScope):\(inferredCategory.rawValue)"
        affinity[inferredCategory.rawValue, default: 0] += 1
        affinity[scopedKey, default: 0] += 2
        if (affinity[inferredCategory.rawValue] ?? 0) > 12 || (affinity[scopedKey] ?? 0) > 16 {
            for key in affinity.keys {
                affinity[key] = max(0, (affinity[key] ?? 0) / 2)
            }
        }
        UserDefaults.standard.set(affinity, forKey: StudioWorkspaceModel.categoryAffinityStorageKey)

        // Time-decayed EMA intent telemetry (14-day half-life) + legacy mirror
        let currentIntent = Self.inferredIntentKey(from: lower)
        let intentKey = "\(mediaScope):\(currentIntent)"
        var intentAffinity = StudioWorkspaceModel.savedIntentAffinity()
        intentAffinity[intentKey, default: 0] += 2
        if (intentAffinity[intentKey] ?? 0) > 20 {
            for k in intentAffinity.keys {
                intentAffinity[k] = max(0, (intentAffinity[k] ?? 0) / 2)
            }
        }
        UserDefaults.standard.set(intentAffinity, forKey: StudioWorkspaceModel.intentAffinityStorageKey)

        let nowTs = Date.now.timeIntervalSince1970
        var emaWeights = Self.decayedIntentAffinityWeights()
        emaWeights[intentKey] = min(14.0, (emaWeights[intentKey] ?? 0) + 2.5)
        let serializedEMA: [String: [String: Double]] = emaWeights.mapValues { ["w": $0, "t": nowTs] }
        UserDefaults.standard.set(serializedEMA, forKey: StudioWorkspaceModel.intentAffinityEMAV2StorageKey)

        // Markov next-step transition memory (both exact prompt and language-agnostic intent-to-intent graph)
        if let prevAction = previousActionLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !prevAction.isEmpty {
            let prevKey = prevAction.lowercased()
            var transitions = StudioWorkspaceModel.savedPromptTransitions()
            var nextList = transitions[prevKey] ?? []
            nextList.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
            nextList.insert(trimmed, at: 0)
            transitions[prevKey] = Array(nextList.prefix(3))
            if transitions.count > 24 {
                let keepKeys = Array(transitions.keys.prefix(24))
                transitions = transitions.filter { keepKeys.contains($0.key) }
            }
            UserDefaults.standard.set(transitions, forKey: StudioWorkspaceModel.transitionAffinityStorageKey)

            let prevIntent = Self.inferredIntentKey(from: prevKey)
            if prevIntent != currentIntent {
                var intentGraph = StudioWorkspaceModel.savedIntentTransitions()
                var nextMap = intentGraph[prevIntent] ?? [:]
                nextMap[currentIntent] = min(10.0, (nextMap[currentIntent] ?? 0) + 1.5)
                intentGraph[prevIntent] = nextMap
                UserDefaults.standard.set(intentGraph, forKey: StudioWorkspaceModel.intentTransitionsV2StorageKey)
            }
        }
        Self.invalidateAffinityCaches()
    }

    /// Detects the user's live typing language via fast script detection + Apple `NLLanguageRecognizer`
    /// so bilingual/multilingual users (e.g. typing Korean on an English macOS or English on a Korean macOS)
    /// receive organic live completions in the exact language they are typing.
    private static func resolvedTypingNLLanguage(for query: String?) -> NLLanguage {
        let appLang = activeAppNLLanguage
        guard let raw = query?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count >= 2 else {
            return appLang
        }
        if raw.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
            return .korean
        }
        if raw.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) {
            return .japanese
        }
        if raw.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            return appLang == .traditionalChinese ? .traditionalChinese : .simplifiedChinese
        }
        let words = raw.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2 || raw.count >= 8 else { return appLang }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(raw.prefix(200)))
        if let (lang, conf) = recognizer.languageHypotheses(withMaximum: 1).first, conf >= 0.78 {
            return lang
        }
        return appLang
    }

    /// Verifies that an AI-generated suggestion is genuinely written in the expected target language
    /// (either the app's UI locale or the user's live typing language) so off-language leaks are filtered out.
    private static func matchesLanguage(_ text: String, expected: NLLanguage) -> Bool {
        switch expected {
        case .korean:
            return text.unicodeScalars.contains { $0.value >= 0xAC00 && $0.value <= 0xD7A3 }
        case .japanese:
            return text.unicodeScalars.contains { ($0.value >= 0x3040 && $0.value <= 0x30FF) || ($0.value >= 0x4E00 && $0.value <= 0x9FFF) }
        case .simplifiedChinese, .traditionalChinese:
            return text.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        case .english:
            return !text.unicodeScalars.contains { ($0.value >= 0xAC00 && $0.value <= 0xD7A3) || ($0.value >= 0x3040 && $0.value <= 0x30FF) || ($0.value >= 0x4E00 && $0.value <= 0x9FFF) }
        default:
            // For European languages (de, es, fr, it, pt), reject clearly English AI leaks
            if text.count >= 12, let detected = NLLanguageRecognizer.dominantLanguage(for: text), detected == .english {
                return false
            }
            return true
        }
    }

    /// Filters on-device Apple Intelligence suggestions so they match the expected language
    /// (app locale or live typing language), never contradict probed file signals, and never echo raw filenames.
    private func sanitizeAISuggestions(_ raw: [String], expectedLanguage: NLLanguage? = nil) -> [String] {
        let targetLang = expectedLanguage ?? Self.activeAppNLLanguage
        let hasSilentVideo = hasVideos && !hasAudio && !attachedFileSignals.videoHasAudioTrack
        let isPureMusicAudio = hasAudio && !hasVideos && attachedFileSignals.isLikelyMusicOrInstrumental
        let fileExtPattern = try? NSRegularExpression(pattern: #"\.(heic|jpeg|jpg|png|mov|mp4|mkv|m4a|mp3|wav|pdf|csv|json|srt|zip)\b"#, options: .caseInsensitive)
        var seen = Set<String>()
        return raw.compactMap { line -> String? in
            let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.count >= 4, clean.count <= 96 else { return nil }
            guard Self.matchesLanguage(clean, expected: targetLang) else { return nil }
            let lower = clean.lowercased()
            if lower.hasPrefix("this video ") || lower.hasPrefix("this photo ") || lower.hasPrefix("this pdf ") || lower.hasPrefix("these photos ") {
                return nil
            }
            if hasSilentVideo {
                if lower.contains("transcrib") || lower.contains("mute") || lower.contains("전사") || lower.contains("음소거") || lower.contains("소리 제거") {
                    return nil
                }
            }
            if isPureMusicAudio {
                if lower.contains("meeting notes") || lower.contains("회의록") || lower.contains("transcribe speech") || lower.contains("음성 전사") {
                    return nil
                }
            }
            if let regex = fileExtPattern,
               regex.firstMatch(in: clean, range: NSRange(location: 0, length: (clean as NSString).length)) != nil,
               (clean.contains("IMG_") || clean.contains("DSC") || clean.contains("Screen Shot") || clean.contains("스크린샷")) {
                return nil
            }
            guard seen.insert(lower).inserted else { return nil }
            return clean
        }
    }

    private var currentMediaAffinityScope: String {
        if attachedURLs.isEmpty { return "fileFree" }
        if hasVideos && !hasImages && !hasAudio && !hasPDFs { return "video" }
        if hasImages && !hasVideos && !hasAudio && !hasPDFs { return "image" }
        if hasAudio && !hasVideos && !hasImages && !hasPDFs { return "audio" }
        if hasPDFs && !hasVideos && !hasImages && !hasAudio { return "pdf" }
        if hasTextDocuments && !hasVideos && !hasImages && !hasAudio && !hasPDFs { return "text" }
        return "mixed"
    }

    @ObservationIgnored private var skippedSuggestionPrompts: Set<String> = []

    /// Resolves the localized display name of the best target translation language based on
    /// the active app language setting and the detected document language across all 10 languages.
    private static func preferredTranslationTargetDisplayName(forDetectedDocLanguage detectedDocLang: String?) -> String {
        let appLang = activeAppNLLanguage
        let docRaw = (detectedDocLang ?? "").lowercased()
        let isDocSameAsApp: Bool = {
            switch appLang {
            case .korean: return docRaw.hasPrefix("ko")
            case .japanese: return docRaw.hasPrefix("ja")
            case .simplifiedChinese, .traditionalChinese: return docRaw.hasPrefix("zh")
            case .german: return docRaw.hasPrefix("de")
            case .spanish: return docRaw.hasPrefix("es")
            case .french: return docRaw.hasPrefix("fr")
            case .italian: return docRaw.hasPrefix("it")
            case .portuguese: return docRaw.hasPrefix("pt")
            default: return docRaw.hasPrefix("en")
            }
        }()
        if isDocSameAsApp {
            return appLang == .english ? String(localized: "Korean") : String(localized: "English")
        }
        switch appLang {
        case .korean: return String(localized: "Korean")
        case .japanese: return String(localized: "Japanese")
        case .simplifiedChinese, .traditionalChinese: return String(localized: "Chinese")
        case .german: return String(localized: "German")
        case .spanish: return String(localized: "Spanish")
        case .french: return String(localized: "French")
        case .italian: return String(localized: "Italian")
        case .portuguese: return String(localized: "Portuguese")
        default: return String(localized: "English")
        }
    }

    /// Rotates secondary suggestion candidates and softly demotes skipped prompts so users
    /// genuinely discover fresh workflows every time they tap "More ideas".
    func cycleSuggestions() {
        let currentVisible = displayedSuggestions.map { $0.prompt.lowercased() }
        for p in currentVisible {
            skippedSuggestionPrompts.insert(p)
        }
        if skippedSuggestionPrompts.count > 18 {
            skippedSuggestionPrompts.removeAll()
        }
        suggestionRotationSeed &+= 1
    }

    /// Debounced on-device Apple Intelligence (`FoundationModels`) live completion while typing
    /// with instant LRU cache recall and post-result follow-up awareness.
    func scheduleLiveTypingSuggestions() {
        liveSuggestionTask?.cancel()
        let query = activePromptQuery
        guard !isRunning, query.count >= 2, SmartPresetAssistant.availability == .available else {
            if query.isEmpty {
                aiLiveTypingSuggestions = []
                liveTypingQueryKey = ""
            }
            return
        }
        let normalizedKey = query.lowercased()
        if let cached = aiLiveTypingCache[normalizedKey], !cached.isEmpty {
            liveTypingQueryKey = normalizedKey
            aiLiveTypingSuggestions = cached
            return
        }
        if normalizedKey == liveTypingQueryKey && !aiLiveTypingSuggestions.isEmpty {
            return
        }
        let count = attachedURLs.count
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasTxt = hasTextDocuments
        let richMeta = attachedFileSignals.richContextSummary
        let recentSnapshot = recentExecutedPrompts
        let latestContext: String? = latestResult.map { res in
            let exts = Array(Set(res.outputFiles.map { $0.fileExtension.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
            return "\(res.actionLabel) (\(res.outputFiles.count) output file(s)\(exts.isEmpty ? "" : ": " + exts))"
        }

        // Adaptive debounce: respond faster at word boundaries (space / completed phrase), gentler mid-word
        let endsAtWordBoundary = promptText.last?.isWhitespace == true || query.count >= 6
        let debounceMs = endsAtWordBoundary ? 210 : 330

        let flowHint = Self.inferTypingFlowHint(for: query)
        let expectedTypingLang = Self.resolvedTypingNLLanguage(for: query)

        liveSuggestionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(debounceMs))
            guard !Task.isCancelled, let self else { return }
            guard self.activePromptQuery.lowercased() == normalizedKey, !self.isRunning else { return }
            let corrected = Self.layoutCorrectedQueryIfNeeded(query)
            let generated = await StudioAgentRunner.suggestLiveCompletions(
                partialQuery: query,
                layoutCorrectedQuery: corrected,
                fileCount: count,
                hasVideos: hasVid,
                hasImages: hasImg,
                hasAudio: hasAud,
                hasPDFs: hasPDF,
                hasTextDocuments: hasTxt,
                richFileContext: richMeta.isEmpty ? nil : richMeta,
                latestResultContext: latestContext,
                typingFlowHint: flowHint,
                recentPrompts: recentSnapshot,
                onPartial: { [weak self] partialRaw in
                    Task { @MainActor [weak self] in
                        guard let self, self.activePromptQuery.lowercased() == normalizedKey, !self.isRunning else { return }
                        let filteredPartial = self.sanitizeAISuggestions(partialRaw, expectedLanguage: expectedTypingLang)
                        guard !filteredPartial.isEmpty else { return }
                        self.liveTypingQueryKey = normalizedKey
                        self.aiLiveTypingSuggestions = filteredPartial.enumerated().map { idx, text in
                            StudioSuggestionItem(
                                id: "ai-live-\(idx)-\(text.hashValue)",
                                prompt: text,
                                siriHint: text
                            )
                        }
                    }
                }
            )
            let filtered = self.sanitizeAISuggestions(generated, expectedLanguage: expectedTypingLang)
            guard !Task.isCancelled, self.activePromptQuery.lowercased() == normalizedKey, !filtered.isEmpty else {
                return
            }
            let items = filtered.enumerated().map { idx, text in
                StudioSuggestionItem(
                    id: "ai-live-\(idx)-\(text.hashValue)",
                    prompt: text,
                    siriHint: text
                )
            }
            if self.aiLiveTypingCache.count > 24 {
                self.aiLiveTypingCache.removeAll()
            }
            self.aiLiveTypingCache[normalizedKey] = items
            self.liveTypingQueryKey = normalizedKey
            self.aiLiveTypingSuggestions = items
        }
    }

    /// Analyzes the user's live typing stream across 10 languages to detect multi-step chain
    /// momentum (e.g. '하고', '그리고', 'then', '->', 'それから', '然后') and target platform
    /// destinations (Instagram/Reels, YouTube/Shorts, Discord, Slack, Notion, Email) so
    /// FoundationModels tailors live completions organically.
    private static func inferTypingFlowHint(for query: String) -> String? {
        let lower = query.lowercased()
        var hints: [String] = []
        let chainConnectors = [
            "하고", "그리고", "다음에", "후에", "해서", "한 뒤", "then", "and then", "->", "→",
            "それから", "そして", "然后", "接著", "dann", "puis", "luego", "e poi", "e depois"
        ]
        if chainConnectors.contains(where: { lower.contains($0) }) {
            hints.append("multi-step chained workflow requested")
        }
        if lower.contains("insta") || lower.contains("reels") || lower.contains("인스타") || lower.contains("릴스") {
            hints.append("target platform: Instagram / Reels (9:16 or 4:5)")
        } else if lower.contains("youtube") || lower.contains("shorts") || lower.contains("유튜브") || lower.contains("쇼츠") {
            hints.append("target platform: YouTube / Shorts")
        } else if lower.contains("discord") || lower.contains("디스코드") || lower.contains("카톡") || lower.contains("kakao") {
            hints.append("target platform: Messenger / Discord (under 10 MB compact share)")
        } else if lower.contains("slack") || lower.contains("notion") || lower.contains("슬랙") || lower.contains("노션") || lower.contains("email") || lower.contains("메일") {
            hints.append("target platform: Work share (Markdown / PDF / compact WebP / briefing)")
        } else if lower.contains("figma") || lower.contains("illustrator") || lower.contains("svg") || lower.contains("벡터") || lower.contains("피그마") || lower.contains("일러스트레이터") {
            hints.append("target platform: Vector Design (scalable .svg vectorization)")
        } else if lower.contains("books") || lower.contains("kindle") || lower.contains("epub") || lower.contains("전자책") || lower.contains("이북") || lower.contains("電子書籍") {
            hints.append("target platform: Apple Books / eReader (.epub reflowable eBook)")
        } else if lower.contains("final cut") || lower.contains("davinci") || lower.contains("premiere") || lower.contains("lightroom") || lower.contains("lut") || lower.contains("파이널컷") || lower.contains("다빈치") || lower.contains("색감") {
            hints.append("target platform: Pro Color Grading (17x17x17 3D .cube LUT)")
        } else if lower.contains("jira") || lower.contains("linear") || lower.contains("trello") || lower.contains("kanban") || lower.contains("칸반") || lower.contains("스프린트") {
            hints.append("target platform: Project Tracking (interactive Kanban action board .html)")
        } else if lower.contains("garageband") || lower.contains("logic") || lower.contains("ableton") || lower.contains("midi") || lower.contains("미디") || lower.contains("악보") || lower.contains("楽譜") || lower.contains("扒谱") {
            hints.append("target platform: DAW / Music Production (editable Standard MIDI .mid score or studio audio synth)")
        } else if lower.contains("karaoke") || lower.contains("mr") || lower.contains("반주") || lower.contains("보컬") || lower.contains("stem") || lower.contains("カラオケ") || lower.contains("伴奏") {
            hints.append("target goal: Vocal & Instrumental Stem Separation (.m4a)")
        } else if lower.contains("8d") || lower.contains("spatial") || lower.contains("binaural") || lower.contains("공간음향") || lower.contains("입체음향") || lower.contains("立体音響") || lower.contains("空间音频") {
            hints.append("target goal: 3D Spatial Binaural Audio (.m4a)")
        } else if lower.contains("font") || lower.contains("typeface") || lower.contains("폰트") || lower.contains("서체") || lower.contains("フォント") || lower.contains("字体") {
            hints.append("target goal: CoreText Interactive Type Specimen & CSS/SwiftUI kit (.html)")
        } else if lower.contains("haptic") || lower.contains("ahap") || lower.contains("tactile") || lower.contains("햅틱") || lower.contains("진동") || lower.contains("触覚") || lower.contains("触感") {
            hints.append("target platform: Apple CoreHaptics (.ahap tactile audio pattern)")
        } else if lower.contains("wallpaper") || lower.contains("배경화면") || lower.contains("壁紙") || lower.contains("壁纸") || lower.contains("桌布") {
            hints.append("target platform: macOS Dynamic Light/Dark Appearance Wallpaper (.heic)")
        } else if lower.contains("pose") || lower.contains("skeleton") || lower.contains("workout") || lower.contains("자세") || lower.contains("관절") || lower.contains("폼") || lower.contains("姿勢") || lower.contains("姿态") {
            hints.append("target goal: Vision AI 19-joint Body Pose & Biomechanics HUD (.png / .mp4)")
        } else if lower.contains("lyric") || lower.contains("lrc") || lower.contains("가사") || lower.contains("리릭") || lower.contains("歌詞") || lower.contains("歌词") {
            hints.append("target goal: Apple Music-style Liquid Glass Synced Lyric Video (.mp4) or .lrc lyrics")
        } else if lower.contains("lofi") || lower.contains("lo-fi") || lower.contains("slowed") || lower.contains("nightcore") || lower.contains("master") || lower.contains("로파이") || lower.contains("마스터링") {
            hints.append("target goal: AVAudioEngine DSP Mastering / Mood Transformation (.m4a)")
        } else if lower.contains("sqlite") || lower.contains("schema") || lower.contains("database") || lower.contains("스키마") || lower.contains("데이터베이스") {
            hints.append("target goal: On-device SQLite3 Explorer (.html) or CSV/JSON table export")
        } else if lower.contains("swatch") || lower.contains(".ase") || lower.contains("photoshop") || lower.contains("procreate") || lower.contains("스와치") {
            hints.append("target platform: Adobe Swatch Exchange (.ase) color palette")
        } else if lower.contains("raw") || lower.contains("dng") || lower.contains("현상") || lower.contains("現像") {
            hints.append("target goal: Camera RAW Film Lab development via CIRAWFilter (Display P3 .heic/.png/.tiff)")
        } else if lower.contains("wallet") || lower.contains("pkpass") || lower.contains("ticket") || lower.contains("boarding") || lower.contains("월렛") || lower.contains("티켓") || lower.contains("탑승권") {
            hints.append("target platform: Apple Wallet pass bundle (.pkpass)")
        } else if lower.contains("musicxml") || lower.contains("sheet music") || lower.contains("악보") || lower.contains("楽譜") || lower.contains("乐谱") {
            hints.append("target goal: MusicXML 4.0 engraved digital sheet music (.musicxml)")
        } else if lower.contains("anki") || lower.contains("apkg") || lower.contains("안키") || lower.contains("암기") || lower.contains("闪卡") {
            hints.append("target platform: Anki spaced-repetition flashcard deck (.apkg)")
        } else if lower.contains("long exposure") || lower.contains("light trail") || lower.contains("chrono") || lower.contains("장노출") || lower.contains("궤적") || lower.contains("잔상") {
            hints.append("target goal: Vision-stabilized computational long-exposure or stroboscopic action chrono-sequence (.png)")
        } else if lower.contains("diff") || lower.contains("patch") || lower.contains("패치") || lower.contains("差分") {
            hints.append("target goal: POSIX unified diff patch (.diff)")
        } else if lower.contains("xcstrings") || lower.contains("plist") || lower.contains("번역 누락") || lower.contains("localization") {
            hints.append("target goal: Apple Property List (.plist) conversion or Xcode String Catalog (.xcstrings) coverage audit")
        }
        // Negation & constraint awareness across languages
        if lower.contains("without crop") || lower.contains("no crop") || lower.contains("자르지 말고") || lower.contains("안 자르고") || lower.contains("切らずに") || lower.contains("不裁剪") || lower.contains("ohne zuschnitt") || lower.contains("sin recortar") || lower.contains("sans recadrer") {
            hints.append("constraint: preserve full frame without cropping (pad/fit)")
        }
        if lower.contains("keep background") || lower.contains("without removing background") || lower.contains("배경 유지") || lower.contains("배경 그대로") || lower.contains("背景を残") || lower.contains("保留背景") {
            hints.append("constraint: keep original background intact")
        }
        if lower.contains("keep transparency") || lower.contains("alpha") || lower.contains("투명 유지") || lower.contains("투명도 유지") || lower.contains("透過維持") || lower.contains("保留透明") {
            hints.append("constraint: preserve alpha transparency (PNG/WebP)")
        }
        if lower.contains("lossless") || lower.contains("무손실") || lower.contains("화질 유지") || lower.contains("無劣化") || lower.contains("无损") || lower.contains("verlustfrei") {
            hints.append("constraint: lossless / highest fidelity output")
        }
        if lower.contains("too dark") || lower.contains("어두워") || lower.contains("어둡") || lower.contains("暗い") || lower.contains("太暗") {
            hints.append("symptom fix: brighten exposure and pro-enhance clarity")
        } else if lower.contains("blurry") || lower.contains("out of focus") || lower.contains("흐릿") || lower.contains("초점") || lower.contains("ぼやけ") || lower.contains("模糊") {
            hints.append("symptom fix: upscale 2x and sharpen blurry focus")
        } else if lower.contains("too quiet") || lower.contains("소리 작") || lower.contains("목소리 작") || lower.contains("声が小さい") || lower.contains("声音太小") {
            hints.append("symptom fix: boost vocal clarity and normalize audio loudness")
        } else if lower.contains("flat sound") || lower.contains("muddy") || lower.contains("답답한 소리") || lower.contains("먹먹") || lower.contains("こもっ") || lower.contains("发闷") {
            hints.append("symptom fix: run Studio Audio Mastering (-14 LUFS EQ + limiter)")
        } else if lower.contains("overexposed") || lower.contains("blown") || lower.contains("backlit") || lower.contains("하이라이트 날아") || lower.contains("역광") || lower.contains("白飛び") || lower.contains("过曝") {
            hints.append("symptom fix: recover blown highlights and lift shadows via HDR / RAW development")
        } else if lower.contains("memorize") || lower.contains("exam") || lower.contains("시험") || lower.contains("외워") || lower.contains("암기") || lower.contains("暗記") || lower.contains("背诵") {
            hints.append("symptom fix: synthesize active-recall Anki spaced-repetition deck (.apkg)")
        } else if lower.contains("crowd") || lower.contains("silky") || lower.contains("사람 지워") || lower.contains("유동인구") || lower.contains("人混み") {
            hints.append("symptom fix: stack aligned frames with ND long-exposure smoothing")
        } else if lower.contains("untranslated") || lower.contains("missing key") || lower.contains("번역 빠진") || lower.contains("번역 누락") || lower.contains("未翻訳") || lower.contains("未翻译") {
            hints.append("symptom fix: audit .xcstrings localization coverage and missing keys")
        }
        return hints.isEmpty ? nil : hints.joined(separator: "; ")
    }

    func isPromptPinned(_ prompt: String) -> Bool {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return pinnedPrompts.contains(trimmed)
    }

    func togglePinPrompt(_ prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = pinnedPrompts.firstIndex(of: trimmed) {
            pinnedPrompts.remove(at: idx)
        } else {
            pinnedPrompts.insert(trimmed, at: 0)
            if pinnedPrompts.count > 8 {
                pinnedPrompts = Array(pinnedPrompts.prefix(8))
            }
            let recipeIntent = RunSavedStudioRecipeIntent()
            recipeIntent.recipe = StudioRecipeEntity(id: trimmed, prompt: trimmed)
            Self.donate(recipeIntent)
        }
        UserDefaults.standard.set(pinnedPrompts, forKey: Self.pinnedPromptsStorageKey)
        StudioSpotlightRecipeIndexer.syncPinnedRecipes(pinnedPrompts)
    }

    @ObservationIgnored private var runningTask: Task<Void, Never>?
    @ObservationIgnored private var progressPulseTask: Task<Void, Never>?
    @ObservationIgnored private var progressCeiling: Double = 0.14
    @ObservationIgnored private var activeStepRangeStart: Double = 0.24
    @ObservationIgnored private var activeStepRangeEnd: Double = 0.92
    @ObservationIgnored private var activeRunID = UUID()
    @ObservationIgnored private var signalProbeTask: Task<Void, Never>?
    @ObservationIgnored private var initialSuggestionTask: Task<Void, Never>?
    @ObservationIgnored private var liveSuggestionTask: Task<Void, Never>?
    @ObservationIgnored private var followUpTask: Task<Void, Never>?
    @ObservationIgnored private var activeSecurityScopedURLs: [String: URL] = [:]
    @ObservationIgnored private var recentTurnMemory: [StudioAgentTurnMemory] = []
    @ObservationIgnored private var latestOutputFiles: [IntentFile] = []

    isolated deinit {
        runningTask?.cancel()
        progressPulseTask?.cancel()
        liveSuggestionTask?.cancel()
        for url in activeSecurityScopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
    }

    // MARK: - Media Classification

    var hasVideos: Bool {
        attachedURLs.contains { ContentViewModelSupport.isVideoInputURL($0) }
    }

    var hasImages: Bool {
        attachedURLs.contains { ContentViewModelSupport.isImageInputURL($0) }
    }

    var hasAudio: Bool {
        attachedURLs.contains { Self.isPureAudioURL($0) }
    }

    var videoCount: Int {
        attachedURLs.filter { ContentViewModelSupport.isVideoInputURL($0) }.count
    }

    var imageCount: Int {
        attachedURLs.filter { ContentViewModelSupport.isImageInputURL($0) }.count
    }

    var audioCount: Int {
        attachedURLs.filter { Self.isPureAudioURL($0) }.count
    }

    var hasPDFs: Bool {
        attachedURLs.contains { $0.pathExtension.lowercased() == "pdf" }
    }

    var pdfCount: Int {
        attachedURLs.filter { $0.pathExtension.lowercased() == "pdf" }.count
    }

    var hasTextDocuments: Bool {
        attachedURLs.contains { Self.isTextDocumentURL($0) }
    }

    var textDocumentCount: Int {
        attachedURLs.filter { Self.isTextDocumentURL($0) }.count
    }

    var hasZIPs: Bool {
        attachedURLs.contains { Self.isZIPURL($0) }
    }

    var zipCount: Int {
        attachedURLs.filter { Self.isZIPURL($0) }.count
    }

    var canRun: Bool {
        !isRunning
            && !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!attachedURLs.isEmpty || SmartPresetAssistant.availability == .available)
    }

    /// Non-empty query when the user is actively typing a prompt different from the last completed run.
    var activePromptQuery: String {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if latestResult != nil,
           let lastExecuted = lastExecutedPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lastExecuted.isEmpty,
           trimmed.caseInsensitiveCompare(lastExecuted) == .orderedSame {
            return ""
        }
        return trimmed
    }

    /// True when the user is actively typing a new query so live suggestions appear directly under the input bar.
    var isFilteringSuggestionsWhileTyping: Bool {
        !activePromptQuery.isEmpty
    }

    var shouldDisplaySuggestions: Bool {
        !isRunning
            && errorMessage == nil
            && !displayedSuggestions.isEmpty
    }

    // MARK: - File Management

    func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let expanded = OutputPathUtilities.expandImportedURLs(urls)
        let incoming = expanded.files.isEmpty ? urls : expanded.files
        var existingPaths = Set(attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) })

        for url in incoming {
            let path = url.standardizedFileURL.path(percentEncoded: false)
            guard !existingPaths.contains(path) else { continue }
            if url.startAccessingSecurityScopedResource() {
                activeSecurityScopedURLs[path] = url
            }
            attachedURLs.append(url)
            existingPaths.insert(path)
        }
        errorMessage = nil
        latestResult = nil
        latestOutputFiles.removeAll()
        suggestionRotationSeed &+= 1
        showsSuggestions = !hasExecutedInSession
        SmartPresetAssistant.prewarmIfAvailable()
        StudioAgentRunner.prewarmSession()
        Self.prewarmWordEmbeddingsIfNeeded()
        refreshFileSignalsAndSuggestions()
        syncSpotlightStudioFiles()
    }

    func removeFile(_ url: URL) {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        attachedURLs.removeAll { $0.standardizedFileURL.path(percentEncoded: false) == path }
        if let scoped = activeSecurityScopedURLs.removeValue(forKey: path) {
            scoped.stopAccessingSecurityScopedResource()
        }
        if attachedURLs.isEmpty {
            hasExecutedInSession = false
            attachedFileSignals = StudioAttachmentSignals()
            aiInitialSuggestions.removeAll()
        }
        latestResult = nil
        latestOutputFiles.removeAll()
        errorMessage = nil
        suggestionRotationSeed &+= 1
        showsSuggestions = !hasExecutedInSession
        if !attachedURLs.isEmpty {
            refreshFileSignalsAndSuggestions()
        }
        syncSpotlightStudioFiles()
    }

    func clearFiles() {
        guard !isRunning else { return }
        signalProbeTask?.cancel()
        initialSuggestionTask?.cancel()
        liveSuggestionTask?.cancel()
        followUpTask?.cancel()
        stopProgressPulse()
        attachedURLs.removeAll()
        attachedFileSignals = StudioAttachmentSignals()
        for url in activeSecurityScopedURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
        activeSecurityScopedURLs.removeAll()
        recentTurnMemory.removeAll()
        latestOutputFiles.removeAll()
        resultHistory.removeAll()
        aiInitialSuggestions.removeAll()
        aiLiveTypingSuggestions.removeAll()
        aiLiveTypingCache.removeAll()
        liveTypingQueryKey = ""
        aiFollowUpPrompts.removeAll()
        promptText = ""
        latestResult = nil
        errorMessage = nil
        statusMessage = nil
        livePlanSummary = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        resetExecutionProgressState()
        hasExecutedInSession = false
        showsSuggestions = true
        syncSpotlightStudioFiles()
        Self.pruneStaleStudioTempFiles()
    }

    /// Removes stale temporary Studio output files older than 24 hours in the background
    /// so repeated runs never bloat temporary disk storage.
    private nonisolated static func pruneStaleStudioTempFiles() {
        Task.detached(priority: .background) {
            let fm = FileManager.default
            let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
            let folders = ["StudioOutputs", "StudioSiriImports", "StudioSiriClipboard"]
            for folder in folders {
                let dir = URL.temporaryDirectory.appending(path: folder, directoryHint: .isDirectory)
                guard let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for item in items {
                    if let modDate = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate),
                       modDate < cutoff {
                        try? fm.removeItem(at: item)
                    }
                }
            }
        }
    }

    /// Probes real metadata & Vision signals (orientation, duration, file size, EXIF/GPS, faces,
    /// QR/barcodes, documents, scanned/locked PDF, document language) and feeds them into both
    /// instant categorized suggestions and on-device Apple Intelligence.
    private func refreshFileSignalsAndSuggestions() {
        signalProbeTask?.cancel()
        initialSuggestionTask?.cancel()
        liveSuggestionTask?.cancel()
        aiInitialSuggestions = []
        aiLiveTypingSuggestions = []
        aiLiveTypingCache.removeAll()
        liveTypingQueryKey = ""
        guard !attachedURLs.isEmpty else {
            attachedFileSignals = StudioAttachmentSignals()
            return
        }

        let urlsSnapshot = attachedURLs
        let filenames = attachedURLs.map(\.lastPathComponent)
        let snapshotPaths = attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasTxt = hasTextDocuments
        let recentSnapshot = recentExecutedPrompts

        signalProbeTask = Task { [weak self] in
            let probed = await StudioAttachmentSignalProber.probe(urls: urlsSnapshot)
            guard !Task.isCancelled, let self else { return }
            let currentPaths = self.attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
            guard currentPaths == snapshotPaths else { return }
            self.attachedFileSignals = probed

            guard SmartPresetAssistant.availability == .available else { return }
            self.initialSuggestionTask?.cancel()
            self.initialSuggestionTask = Task { [weak self] in
                let generated = await StudioAgentRunner.suggestInitialPrompts(
                    filenames: filenames,
                    hasVideos: hasVid,
                    hasImages: hasImg,
                    hasAudio: hasAud,
                    hasPDFs: hasPDF,
                    hasTextDocuments: hasTxt,
                    richFileContext: probed.richContextSummary,
                    recentPrompts: recentSnapshot,
                    onPartial: { [weak self] partialRaw in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            let livePaths = self.attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
                            guard livePaths == snapshotPaths else { return }
                            let filteredPartial = self.sanitizeAISuggestions(partialRaw)
                            guard !filteredPartial.isEmpty else { return }
                            self.aiInitialSuggestions = filteredPartial.enumerated().map { idx, text in
                                StudioSuggestionItem(
                                    id: "ai-init-\(idx)-\(text.hashValue)",
                                    prompt: text,
                                    siriHint: text
                                )
                            }
                        }
                    }
                )
                let filtered = self?.sanitizeAISuggestions(generated) ?? []
                guard !Task.isCancelled, let self, !filtered.isEmpty else { return }
                let livePaths = self.attachedURLs.map { $0.standardizedFileURL.path(percentEncoded: false) }
                guard livePaths == snapshotPaths else { return }
                self.aiInitialSuggestions = filtered.enumerated().map { idx, text in
                    StudioSuggestionItem(
                        id: "ai-init-\(idx)-\(text.hashValue)",
                        prompt: text,
                        siriHint: text
                    )
                }
            }
        }
    }

    /// Feeds one or more Studio output files right back into the workspace for chained transformations.
    func useOutputAsInput(_ urls: [URL]) {
        guard !isRunning, !urls.isEmpty else { return }
        clearFiles()
        hasExecutedInSession = true
        addFiles(urls)
    }

    func selectResultFromHistory(_ result: StudioExecutionResult) {
        latestResult = result
        aiFollowUpPrompts = []
    }

    func dismissResult() {
        followUpTask?.cancel()
        latestResult = nil
        aiFollowUpPrompts = []
        errorMessage = nil
        livePlanSummary = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        suggestionRotationSeed &+= 1
        resetExecutionProgressState()
        showsSuggestions = !hasExecutedInSession
    }

    func cancelExecution() {
        activeRunID = UUID()
        runningTask?.cancel()
        runningTask = nil
        stopProgressPulse()
        isRunning = false
        statusMessage = nil
        livePlanSummary = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        executionStartedAt = nil
        liveExecutedSteps = []
        liveStepTrace = []
        resetExecutionProgressState()
        showsSuggestions = !hasExecutedInSession
    }

    private func startProgressPulse(for runID: UUID) {
        progressPulseTask?.cancel()
        progressPulseTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, let self, self.isRunning, self.activeRunID == runID else {
                    return
                }
                let ceiling = min(max(self.progressCeiling, self.executionProgress), 0.96)
                let gap = ceiling - self.executionProgress
                guard gap > 0.002 else { continue }
                let delta = max(0.002, gap * 0.085)
                self.executionProgress = min(ceiling, self.executionProgress + delta)
            }
        }
    }

    private func stopProgressPulse() {
        progressPulseTask?.cancel()
        progressPulseTask = nil
    }

    private func resetExecutionProgressState() {
        stopProgressPulse()
        executionPhase = .understanding
        executionProgress = 0
        progressCeiling = 0.14
        activeStepRangeStart = 0.24
        activeStepRangeEnd = 0.92
        activeStepSymbol = "sparkles"
        activeStepStartedAt = nil
    }

    private func advanceProgress(
        to floorValue: Double,
        ceiling: Double? = nil,
        phase: StudioExecutionPhase? = nil,
        symbol: String? = nil
    ) {
        let clampedFloor = min(max(floorValue, 0), 0.98)
        if clampedFloor > executionProgress {
            executionProgress = clampedFloor
        }
        if let ceiling {
            progressCeiling = max(executionProgress, min(ceiling, 0.96))
        }
        if let phase {
            executionPhase = phase
        }
        if let symbol {
            activeStepSymbol = symbol
        }
    }

    private func applyPhaseMilestone(_ phase: StudioExecutionPhase) {
        executionPhase = phase
        switch phase {
        case .understanding:
            advanceProgress(to: 0.04, ceiling: 0.12, symbol: phase.symbolName)
        case .planning:
            advanceProgress(to: 0.08, ceiling: 0.19, symbol: phase.symbolName)
        case .inspecting:
            advanceProgress(to: 0.18, ceiling: 0.25, symbol: phase.symbolName)
        case .executing:
            let total = Double(max(livePlannedSteps.count, liveStepTrace.count + 1, 1))
            let completed = Double(liveStepTrace.count)
            let start = 0.24 + (0.68 * (completed / total))
            let end = 0.24 + (0.68 * ((completed + 1) / total))
            activeStepRangeStart = start
            activeStepRangeEnd = end
            advanceProgress(to: start, ceiling: max(start + 0.04, end - 0.03), symbol: activeStepSymbol)
        case .synthesizing:
            activeStepRangeStart = max(executionProgress, 0.82)
            activeStepRangeEnd = 0.96
            advanceProgress(to: max(executionProgress, 0.82), ceiling: 0.96, symbol: "sparkles")
        case .completed:
            stopProgressPulse()
            executionProgress = 1.0
            progressCeiling = 1.0
            activeStepSymbol = "checkmark.circle.fill"
        }
    }

    private func beginActiveStep(label: String, systemImage: String, stepIndex: Int? = nil, totalStepsOverride: Int? = nil) {
        let completed = stepIndex ?? liveStepTrace.count
        let total = max(totalStepsOverride ?? max(livePlannedSteps.count, completed + 1), completed + 1, 1)
        let baseStart: Double = totalStepsOverride != nil ? 0.08 : 0.24
        let span: Double = 0.92 - baseStart
        let start = baseStart + span * (Double(completed) / Double(total))
        let end = baseStart + span * (Double(completed + 1) / Double(total))
        activeStepRangeStart = start
        activeStepRangeEnd = end
        activeStepStartedAt = .now
        activeStepSymbol = systemImage
        executionPhase = .executing
        statusMessage = label
        advanceProgress(to: start, ceiling: max(start + 0.04, end - 0.025))
    }

    private func recordCompletedStepProgress(step: StudioLiveStep, totalStepsOverride: Int? = nil) {
        liveExecutedSteps.append(step.label)
        liveStepTrace.append(step)
        let completed = liveStepTrace.count
        let total = max(totalStepsOverride ?? max(livePlannedSteps.count, completed), completed, 1)
        let baseStart: Double = totalStepsOverride != nil ? 0.08 : 0.24
        let span: Double = 0.92 - baseStart
        let reached = baseStart + span * (Double(completed) / Double(total))
        let nextCeiling = completed < total
            ? baseStart + span * (Double(completed + 1) / Double(total)) - 0.025
            : 0.96
        activeStepRangeStart = reached
        activeStepRangeEnd = min(0.96, nextCeiling + 0.025)
        activeStepStartedAt = .now
        advanceProgress(to: reached, ceiling: max(reached + 0.02, nextCeiling))
    }

    private func updateSubProgress(_ fraction: Double) {
        guard isRunning, fraction.isFinite else { return }
        let clamped = min(max(fraction, 0), 1)
        let span = max(0, activeStepRangeEnd - activeStepRangeStart)
        let mapped = activeStepRangeStart + span * clamped * 0.94
        advanceProgress(to: mapped, ceiling: max(progressCeiling, min(0.96, activeStepRangeEnd - 0.01)))
    }

    private func completeExecution(
        with result: StudioExecutionResult,
        prompt: String,
        inputFiles: [IntentFile],
        runID: UUID
    ) async {
        stopProgressPulse()
        executionPhase = .completed
        executionProgress = 1.0
        progressCeiling = 1.0
        activeStepSymbol = "checkmark.circle.fill"
        activeStepStartedAt = nil
        statusMessage = result.actionLabel

        var enriched = result
        enriched.sourcePrompt = prompt
        if enriched.totalDurationSeconds == nil, let started = executionStartedAt {
            enriched.totalDurationSeconds = max(0.05, Date().timeIntervalSince(started))
        }
        if enriched.stepTrace.isEmpty && !liveStepTrace.isEmpty {
            enriched.stepTrace = liveStepTrace
        }
        if enriched.inputTotalBytes == nil, !inputFiles.isEmpty {
            let totalIn: Int64 = inputFiles.reduce(0) { sum, file in
                guard let url = file.fileURL,
                      let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) else {
                    return sum
                }
                return sum + Int64(bytes)
            }
            if totalIn > 0 {
                enriched.inputTotalBytes = totalIn
            }
        }

        // Brief 100% completion beat so the ring and bar visibly finish before morphing into the result card.
        try? await Task.sleep(for: .milliseconds(200))
        guard activeRunID == runID else { return }
        let prevActionLabel = recentTurnMemory.last?.actionLabel
        recordTurnMemory(prompt: prompt, result: enriched)
        recordRecentExecutedPrompt(prompt, actionLabel: enriched.actionLabel, previousActionLabel: prevActionLabel)
        resultHistory.append(enriched)
        if resultHistory.count > 5 {
            resultHistory.removeFirst(resultHistory.count - 5)
        }
        if !enriched.outputFiles.isEmpty {
            latestOutputFiles = enriched.outputFiles.map { out in
                let ext = out.url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: out.url, filename: out.filename, type: type)
            }
        }
        latestResult = enriched
        lastExecutedPrompt = prompt
        aiFollowUpPrompts = []
        liveExecutedSteps = []
        liveStepTrace = []
        livePlanSummary = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        executionStartedAt = nil
        statusMessage = nil
        isRunning = false

        // Asynchronously generate context-aware Apple Intelligence follow-up prompts
        followUpTask?.cancel()
        let completedID = enriched.id
        let completedResult = enriched
        if SmartPresetAssistant.availability == .available {
            followUpTask = Task { [weak self] in
                let suggested = await StudioAgentRunner.suggestFollowUpPrompts(
                    originalPrompt: prompt,
                    result: completedResult
                )
                let filtered = self?.sanitizeAISuggestions(suggested) ?? []
                guard !Task.isCancelled, let self, self.latestResult?.id == completedID, !filtered.isEmpty else {
                    return
                }
                self.aiFollowUpPrompts = filtered
            }
        }

        syncSpotlightStudioFiles()

        // Donate to Siri / Spotlight so Apple Intelligence learns the user's Studio habits
        let donationIntent = RunStudioAgentIntent()
        donationIntent.inputFiles = inputFiles
        donationIntent.request = prompt
        Self.donate(donationIntent)
    }

    /// Uses on-device Apple Intelligence (`FoundationModels`) to refine a brief draft in the
    /// command bar into a crisp, concrete multi-step Studio workflow tailored to attached files.
    func enhanceCurrentPrompt() {
        let draft = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty, !isRunning, !isEnhancingPrompt, SmartPresetAssistant.availability == .available else {
            return
        }
        isEnhancingPrompt = true
        let count = attachedURLs.count
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasTxt = hasTextDocuments
        let richMeta = attachedFileSignals.richContextSummary
        Task { [weak self] in
            defer { self?.isEnhancingPrompt = false }
            if let enhanced = await StudioAgentRunner.enhancePrompt(
                draft: draft,
                fileCount: count,
                hasVideos: hasVid,
                hasImages: hasImg,
                hasAudio: hasAud,
                hasPDFs: hasPDF,
                hasTextDocuments: hasTxt,
                richFileContext: richMeta.isEmpty ? nil : richMeta
            ), let self, !self.isRunning {
                self.promptText = enhanced
            }
        }
    }

    private func recordTurnMemory(prompt: String, result: StudioExecutionResult) {
        let snippet = result.textOutput.map { text -> String in
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count > 700 ? String(trimmed.prefix(700)) + "…" : trimmed
        }
        recentTurnMemory.append(
            StudioAgentTurnMemory(
                userPrompt: prompt,
                actionLabel: result.actionLabel,
                summary: result.summary,
                outputFilenames: result.outputFiles.map(\.filename),
                textSnippet: snippet
            )
        )
        if recentTurnMemory.count > 4 {
            recentTurnMemory.removeFirst(recentTurnMemory.count - 4)
        }
    }

    // MARK: - Dynamic Context-Aware Natural-Language Suggestions

    private enum StudioSuggestionCategory: String, Hashable {
        case conversion
        case intelligence
        case creative
        case privacy
        case workflow
    }

    private struct StudioCategorizedSuggestion {
        let item: StudioSuggestionItem
        let category: StudioSuggestionCategory
        let priority: Int
    }

    /// Computes normalized semantic tokens for deduplicating near-identical AI & rule-based prompts.
    private static func semanticDeduplicationTokens(for text: String) -> Set<String> {
        let words = tokenizeWords(in: text.lowercased())
            .map { normalizedKoreanStem($0) }
            .filter { $0.count >= 2 && !fillerStopWords.contains($0) }
        return Set(words)
    }

    private static func isSemanticallyDuplicate(_ candidate: String, existingTokenSets: [Set<String>]) -> Bool {
        let candSet = semanticDeduplicationTokens(for: candidate)
        guard candSet.count >= 2 else { return false }
        for existing in existingTokenSets where existing.count >= 2 {
            let intersectionCount = candSet.intersection(existing).count
            guard intersectionCount >= 2 else { continue }
            let unionCount = candSet.union(existing).count
            if unionCount > 0 && (Double(intersectionCount) / Double(unionCount)) >= 0.62 {
                return true
            }
        }
        return false
    }

    /// Checks whether a pinned recipe prompt is compatible with the currently attached media scope
    /// across all 10 supported app languages.
    private func isPinnedPromptCompatibleWithCurrentMedia(_ prompt: String) -> Bool {
        let lower = prompt.lowercased()
        if attachedURLs.isEmpty {
            let fileFreeTokens = [
                "qr", "flashcard", "planner", "invoice", "resume", "mind map", "voiceover", "playground", "illustration", "artwork",
                "와이파이", "플래시카드", "체크리스트", "마인드맵", "일러스트", "그림",
                "フラッシュカード", "プランナー", "イラスト", "思维导图", "思維導圖", "插画", "插畫",
                "karteikarten", "zeitplan", "tarjetas", "planificador", "cartes", "pianificatore", "cartões"
            ]
            return fileFreeTokens.contains { lower.contains($0) }
        }
        if hasVideos {
            let vidTokens = ["video", "mp4", "9:16", "subtitle", "srt", "gif", "bilingual", "영상", "자막", "이중", "쇼츠", "압축", "動画", "ビデオ", "字幕", "视频", "影片", "untertitel", "vidéo", "vídeo"]
            if vidTokens.contains(where: { lower.contains($0) }) { return true }
        }
        if hasImages {
            let imgTokens = ["image", "photo", "background", "webp", "png", "sticker", "exif", "margin", "markdown", "playground", "subject", "배경", "사진", "이미지", "모자이크", "보정", "여백", "피사체", "마크다운", "画像", "写真", "背景", "图片", "照片", "圖片", "bild", "foto", "hintergrund", "fondo", "sfondo", "fundo"]
            if imgTokens.contains(where: { lower.contains($0) }) { return true }
        }
        if hasAudio {
            let audTokens = ["audio", "voice", "mp3", "flac", "ringtone", "transcribe", "loudness", "lufs", "spectrum", "bilingual", "오디오", "음성", "회의", "녹음", "라우드니스", "목소리", "音声", "オーディオ", "音频", "音訊", "stimme", "voix", "voz", "voce"]
            if audTokens.contains(where: { lower.contains($0) }) { return true }
        }
        if hasPDFs {
            let pdfTokens = ["pdf", "ocr", "slide", "summarize", "dark mode", "markdown", "translate", "tag", "요약", "번역", "슬라이드", "다크", "마크다운", "태그", "要約", "翻訳", "摘要", "翻译", "翻譯", "zusammenfass", "résum", "resum", "riassum"]
            if pdfTokens.contains(where: { lower.contains($0) }) { return true }
        }
        if hasTextDocuments {
            let txtTokens = ["csv", "json", "chart", "translate", "summarize", "redact", "bilingual", "srt", "tag", "markdown", "번역", "요약", "차트", "이중", "태그", "翻訳", "翻译", "翻譯", "자막", "字幕", "traduc", "tradui", "übersetz"]
            if txtTokens.contains(where: { lower.contains($0) }) { return true }
        }
        return false
    }

    /// Blends on-device Apple Intelligence tailored suggestions (when available) with
    /// metadata-signal-aware, category-diverse suggestions, compatible pinned recipes,
    /// and post-result follow-ups — with semantic deduplication across all sources.
    private var initialSuggestions: [StudioSuggestionItem] {
        var combined: [StudioSuggestionItem] = []
        var seen = Set<String>()
        var seenTokenSets: [Set<String>] = []

        func appendUnique(_ item: StudioSuggestionItem) {
            let key = item.prompt.lowercased()
            guard seen.insert(key).inserted else { return }
            guard !Self.isSemanticallyDuplicate(item.prompt, existingTokenSets: seenTokenSets) else { return }
            combined.append(item)
            seenTokenSets.append(Self.semanticDeduplicationTokens(for: item.prompt))
        }

        // If a task just completed and the user cleared the prompt field to start a next step,
        // surface context-aware follow-up suggestions first so chaining feels effortless.
        if let result = latestResult {
            let followUps = contextualFollowUpPrompts(for: result)
            for (idx, text) in followUps.prefix(3).enumerated() {
                appendUnique(
                    StudioSuggestionItem(
                        id: "followup-\(result.id.uuidString.prefix(5))-\(idx)",
                        prompt: text,
                        siriHint: text
                    )
                )
            }
        }

        // Surface up to 1 compatible pinned user recipe when it wasn't just executed
        let recentTop = recentExecutedPrompts.first?.lowercased()
        if let pinnedMatch = pinnedPrompts.first(where: {
            $0.lowercased() != recentTop && isPinnedPromptCompatibleWithCurrentMedia($0)
        }) {
            appendUnique(
                StudioSuggestionItem(
                    id: "pin-init-\(pinnedMatch.hashValue)",
                    prompt: pinnedMatch,
                    siriHint: pinnedMatch
                )
            )
        }

        // Blend up to 2 on-device Apple Intelligence tailored suggestions
        for item in aiInitialSuggestions.prefix(2) {
            appendUnique(item)
            if combined.count >= 5 { return combined }
        }

        // Fill remaining slots with category-diverse, metadata-signal-aware suggestions
        for item in dynamicSuggestions {
            appendUnique(item)
            if combined.count >= 5 { break }
        }
        return combined
    }

    /// Adaptive prompt suggestions (shown directly below the prompt composer):
    /// - While typing a new query: blends dynamic parameterized prompts + bilingual/Chosung/fuzzy/lemmatized matches.
    /// - Immediately after a task finishes with the executed prompt still in the field: shows nothing.
    /// - Whenever the prompt field is empty: shows diverse, metadata-aware suggestions (or follow-ups).
    var displayedSuggestions: [StudioSuggestionItem] {
        let query = activePromptQuery
        if !query.isEmpty {
            return matchingSuggestions(for: query)
        }

        if latestResult != nil && !promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }

        return initialSuggestions
    }

    /// Selects a category-balanced, diverse set of suggestions from a rich signal-aware pool
    /// so users see varied capabilities (conversion, AI intelligence, creative, privacy, workflow)
    /// rather than repetitive variations of the same tool.
    private func selectDiverseSuggestions(
        from pool: [StudioCategorizedSuggestion],
        limit: Int = 5
    ) -> [StudioSuggestionItem] {
        guard !pool.isEmpty else { return [] }

        let recentLower = Set(recentExecutedPrompts.prefix(6).map { $0.lowercased() })
        let justExecutedLower = lastExecutedPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let decayedIntentWeights = StudioWorkspaceModel.decayedIntentAffinityWeights()
        let mediaScope = currentMediaAffinityScope

        // Active-extension anti-redundancy: avoid suggesting same-format conversion for a single attached file
        let soleAttachedExt: String? = (attachedURLs.count == 1) ? attachedURLs[0].pathExtension.lowercased() : nil

        // Group by category, boosting time-decayed per-media intent habits while demoting immediate repeats & skipped ideas
        var buckets: [StudioSuggestionCategory: [StudioCategorizedSuggestion]] = [:]
        for entry in pool {
            let lowerPrompt = entry.item.prompt.lowercased()
            let exactJustRanPenalty = (justExecutedLower == lowerPrompt) ? 60 : 0
            let repeatPenalty = recentLower.contains(lowerPrompt) ? 28 : 0
            let skipPenalty = skippedSuggestionPrompts.contains(lowerPrompt) ? 18 : 0
            let sameFormatPenalty: Int = {
                guard let soleExt = soleAttachedExt, entry.category == .conversion else { return 0 }
                if soleExt == "webp" && entry.item.id.contains("webp") { return 42 }
                if soleExt == "mp3" && entry.item.id.contains("audio") { return 42 }
                if soleExt == "flac" && entry.item.id.contains("flac") { return 42 }
                if soleExt == "gif" && entry.item.id.contains("gif") { return 42 }
                return 0
            }()
            let intentKey = "\(mediaScope):\(Self.inferredIntentKey(from: entry.item.prompt))"
            let habitBoost = min(10, Int((decayedIntentWeights[intentKey] ?? 0).rounded()))
            let adjusted = StudioCategorizedSuggestion(
                item: entry.item,
                category: entry.category,
                priority: entry.priority + habitBoost - repeatPenalty - skipPenalty - exactJustRanPenalty - sameFormatPenalty
            )
            buckets[entry.category, default: []].append(adjusted)
        }
        let seed = max(0, suggestionRotationSeed)
        for key in buckets.keys {
            var sorted = buckets[key]!.sorted { $0.priority > $1.priority }
            // Keep the top-priority signal-matched item anchored, subtly rotating secondary items
            if sorted.count >= 3 && seed > 0 {
                let top = sorted.removeFirst()
                let shift = seed % sorted.count
                sorted = Array(sorted[shift...]) + Array(sorted[..<shift])
                sorted.insert(top, at: 0)
            }
            buckets[key] = sorted
        }

        let affinity = StudioWorkspaceModel.savedCategoryAffinity()
        let baseOrder: [StudioSuggestionCategory] = [.intelligence, .conversion, .creative, .workflow, .privacy]
            .sorted { lhs, rhs in
                let la = (affinity["\(mediaScope):\(lhs.rawValue)"] ?? 0) * 2 + (affinity[lhs.rawValue] ?? 0)
                let ra = (affinity["\(mediaScope):\(rhs.rawValue)"] ?? 0) * 2 + (affinity[rhs.rawValue] ?? 0)
                if la != ra { return la > ra }
                return lhs.rawValue < rhs.rawValue
            }
        let orderShift = seed % baseOrder.count
        let categoryOrder = orderShift == 0
            ? baseOrder
            : (Array(baseOrder[orderShift...]) + Array(baseOrder[..<orderShift]))

        var picked: [StudioSuggestionItem] = []
        var seenPrompts = Set<String>()
        var round = 0

        while picked.count < limit {
            var addedInRound = false
            for cat in categoryOrder {
                guard let list = buckets[cat], round < list.count else { continue }
                let candidate = list[round].item
                if seenPrompts.insert(candidate.prompt.lowercased()).inserted {
                    picked.append(candidate)
                    addedInRound = true
                    if picked.count >= limit { break }
                }
            }
            if !addedInRound { break }
            round += 1
        }
        return picked
    }

    var dynamicSuggestions: [StudioSuggestionItem] {
        if attachedURLs.isEmpty {
            let fileFreePool: [StudioCategorizedSuggestion] = [
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-image-playground",
                        prompt: String(localized: "Generate an original illustration with Apple Image Playground"),
                        siriHint: String(localized: "\"Create artwork with Image Playground in Studio\"")
                    ),
                    category: .creative,
                    priority: 96
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-wifi-qr",
                        prompt: String(localized: "Create a printable Wi-Fi guest QR code card PNG"),
                        siriHint: String(localized: "\"Create Wi-Fi QR card in Studio\"")
                    ),
                    category: .creative,
                    priority: 95
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-flashcards",
                        prompt: String(localized: "Generate printable Q&A study flashcards PDF on any topic"),
                        siriHint: String(localized: "\"Create flashcards PDF with Studio\"")
                    ),
                    category: .intelligence,
                    priority: 92
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-planner",
                        prompt: String(localized: "Create a printable checklist, invoice, or weekly planner PDF"),
                        siriHint: String(localized: "\"Create checklist PDF with Studio\"")
                    ),
                    category: .workflow,
                    priority: 90
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-mindmap",
                        prompt: String(localized: "Visualize any topic as a radial mind map or timeline PNG"),
                        siriHint: String(localized: "\"Create mind map with Studio\"")
                    ),
                    category: .creative,
                    priority: 88
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-voiceover",
                        prompt: String(localized: "Synthesize spoken voiceover audio (.m4a) from text"),
                        siriHint: String(localized: "\"Synthesize voiceover audio in Studio\"")
                    ),
                    category: .conversion,
                    priority: 84
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-carousel",
                        prompt: String(localized: "Create a 5-slide 4:5 Instagram carousel on any topic"),
                        siriHint: String(localized: "\"Create Instagram carousel in Studio\"")
                    ),
                    category: .creative,
                    priority: 86
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-matrix",
                        prompt: String(localized: "Create a visual side-by-side comparison matrix PNG"),
                        siriHint: String(localized: "\"Create comparison matrix in Studio\"")
                    ),
                    category: .intelligence,
                    priority: 83
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-invoice",
                        prompt: String(localized: "Create a clean, printable invoice PDF"),
                        siriHint: String(localized: "\"Create invoice PDF in Studio\"")
                    ),
                    category: .workflow,
                    priority: 82
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-resume",
                        prompt: String(localized: "Create a clean single-page resume PDF"),
                        siriHint: String(localized: "\"Create resume PDF in Studio\"")
                    ),
                    category: .workflow,
                    priority: 80
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-quote",
                        prompt: String(localized: "Design a minimalist typography quote card PNG"),
                        siriHint: String(localized: "\"Create quote card in Studio\"")
                    ),
                    category: .creative,
                    priority: 79
                ),
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(
                        id: "ff-barcode",
                        prompt: String(localized: "Generate a crisp Code 128 barcode PNG"),
                        siriHint: String(localized: "\"Generate barcode in Studio\"")
                    ),
                    category: .conversion,
                    priority: 76
                )
            ]
            return selectDiverseSuggestions(from: fileFreePool, limit: 4)
        }

        let vCount = videoCount
        let iCount = imageCount
        let aCount = audioCount
        let pCount = pdfCount
        let tCount = textDocumentCount
        let zCount = zipCount
        let signals = attachedFileSignals

        let hasSubtitleDocs = attachedURLs.contains { ["srt", "vtt"].contains($0.pathExtension.lowercased()) }
        let hasStructuredDocs = attachedURLs.contains { ["csv", "tsv", "json"].contains($0.pathExtension.lowercased()) }

        var pool: [StudioCategorizedSuggestion] = []
        func add(_ id: String, _ prompt: String, _ siriHint: String, _ category: StudioSuggestionCategory, priority: Int = 50) {
            pool.append(
                StudioCategorizedSuggestion(
                    item: StudioSuggestionItem(id: id, prompt: prompt, siriHint: siriHint),
                    category: category,
                    priority: priority
                )
            )
        }

        // 1. Video + Audio mixed
        if vCount > 0 && aCount > 0 && iCount == 0 && pCount == 0 {
            add("va-bgm", String(localized: "Mix this audio softly as background music"), String(localized: "\"Mix background music into this video in Studio\""), .creative, priority: 95)
            add("va-mux", String(localized: "Replace the video's audio with this audio track"), String(localized: "\"Combine this video and audio in Studio\""), .workflow, priority: 90)
            add("va-burn", String(localized: "Generate subtitles and burn them onto the video"), String(localized: "\"Burn subtitles into video with Studio\""), .intelligence, priority: 85)
            add("va-convert", String(localized: "Convert the video to MP4 and audio to M4A"), String(localized: "\"Convert mixed media batch with MyConverter\""), .conversion, priority: 80)
            add("va-zip", String(localized: "Bundle all attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .privacy, priority: 60)
            return selectDiverseSuggestions(from: pool)
        }

        // 1b. Image + 3D .cube LUT mixed (pro color grading synergy!)
        if iCount > 0 && signals.hasColorLUTFile && vCount == 0 && aCount == 0 && pCount == 0 {
            add("ilut-apply", String(localized: "Apply this 3D LUT color grade onto the photo"), String(localized: "\"Apply 3D color LUT in Studio\""), .creative, priority: 100)
            add("ilut-webp", String(localized: "Convert and optimize image to lightweight WebP"), String(localized: "\"Convert images to WebP with MyConverter\""), .conversion, priority: 82)
            add("ilut-zip", String(localized: "Bundle all attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .workflow, priority: 70)
            return selectDiverseSuggestions(from: pool)
        }

        // 2. Video + Image mixed (logo / cover)
        if vCount > 0 && iCount > 0 && aCount == 0 && pCount == 0 {
            add("vi-logo", String(localized: "Stamp this image as a corner logo on the video"), String(localized: "\"Overlay logo on video in Studio\""), .creative, priority: 95)
            add("vi-batch", String(localized: "Convert videos to MP4 and images to WebP"), String(localized: "\"Convert mixed media batch with MyConverter\""), .conversion, priority: 85)
            add("vi-nobg", String(localized: "Remove background from the image as transparent PNG"), String(localized: "\"Remove image background with MyConverter\""), .intelligence, priority: 85)
            add("vi-inspect", String(localized: "Inspect resolution, HDR, codecs, and file sizes"), String(localized: "\"Inspect media batch summary with MyConverter\""), .workflow, priority: 75)
            return selectDiverseSuggestions(from: pool)
        }

        // 3. PDF + Image mixed (contract + signature)
        if pCount > 0 && iCount > 0 && vCount == 0 && aCount == 0 {
            add("pi-sign", String(localized: "Extract the signature and sign the last page of this PDF"), String(localized: "\"Sign PDF with Studio\""), .workflow, priority: 95)
            add("pi-combine", String(localized: "Combine the images into a single PDF"), String(localized: "\"Combine photos into a PDF with MyConverter\""), .conversion, priority: 85)
            add("pi-summary", String(localized: "Extract all text and summarize key points"), String(localized: "\"Summarize files in Studio\""), .intelligence, priority: 90)
            add("pi-zip", String(localized: "Bundle all attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .privacy, priority: 70)
            return selectDiverseSuggestions(from: pool)
        }

        // 4. Video + Subtitle / Text mixed
        if vCount > 0 && tCount > 0 && iCount == 0 && aCount == 0 && pCount == 0 {
            add("vt-burn", hasSubtitleDocs ? String(localized: "Burn these subtitles directly onto the video") : String(localized: "Generate subtitles and burn them onto the video"), String(localized: "\"Burn subtitles into video with Studio\""), .creative, priority: 95)
            add("vt-translate", String(localized: "Translate the subtitles naturally and save"), String(localized: "\"Translate file with Studio\""), .intelligence, priority: 90)
            add("vt-script", String(localized: "Strip subtitle timestamps into a clean transcript"), String(localized: "\"Clean subtitle transcript in Studio\""), .workflow, priority: 80)
            add("vt-compress", String(localized: "Compress the video under 10 MB for sharing"), String(localized: "\"Compress video under 10 MB with MyConverter\""), .conversion, priority: 85)
            return selectDiverseSuggestions(from: pool)
        }

        // 5b. Audio + Timed Lyrics/Subtitles (.lrc / .srt / .vtt) (+ optional cover art image)
        if aCount > 0 && (signals.hasLRCFile || signals.subtitleCueCount > 0) && vCount == 0 && pCount == 0 {
            add("al-lyric-video-916", String(localized: "Render a vertical 9:16 Liquid Glass synced lyric video (.mp4)"), String(localized: "\"Create synced lyric video in Studio\""), .creative, priority: 100)
            add("al-lyric-video-169", String(localized: "Render a widescreen 16:9 Liquid Glass synced lyric video (.mp4)"), String(localized: "\"Create widescreen lyric video in Studio\""), .creative, priority: 95)
            add("al-haptics", String(localized: "Generate a CoreHaptics tactile vibration pattern (.ahap) from this audio"), String(localized: "\"Generate haptic pattern in Studio\""), .workflow, priority: 92)
            add("al-master", String(localized: "Master this track to -14 LUFS with studio EQ & true-peak limiter (.m4a)"), String(localized: "\"Master audio track in Studio\""), .conversion, priority: 88)
            add("al-zip", String(localized: "Bundle all attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .privacy, priority: 68)
            return selectDiverseSuggestions(from: pool)
        }

        // 5. Images + Audio mixed (music slideshow)
        if iCount > 0 && aCount > 0 && vCount == 0 && pCount == 0 {
            add("ia-slideshow", String(localized: "Turn these photos and audio into a slideshow video"), String(localized: "\"Create a photo slideshow video in Studio\""), .creative, priority: 95)
            add("ia-pdf", String(localized: "Combine the photos into a single PDF"), String(localized: "\"Combine photos into a PDF with MyConverter\""), .conversion, priority: 80)
            add("ia-collage", String(localized: "Make a photo collage from these images"), String(localized: "\"Make a photo collage in Studio\""), .workflow, priority: 75)
            add("ia-transcribe", String(localized: "Transcribe the audio and summarize key points"), String(localized: "\"Summarize audio files in Studio\""), .intelligence, priority: 85)
            add("ia-zip", String(localized: "Bundle all attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .privacy, priority: 65)
            return selectDiverseSuggestions(from: pool)
        }

        // 6. Multi-category mixed batch (2+ distinct types)
        let activeTypeCount = [vCount > 0, iCount > 0, aCount > 0, pCount > 0, tCount > 0, zCount > 0].filter { $0 }.count
        if activeTypeCount >= 2 {
            add("mix-convert", String(localized: "Convert each file to its most compatible format"), String(localized: "\"Convert mixed media batch with MyConverter\""), .conversion, priority: 90)
            add("mix-summary", String(localized: "Extract all content and summarize into a PDF report"), String(localized: "\"Summarize files in Studio\""), .intelligence, priority: 92)
            add("mix-zip", String(localized: "Bundle all attached files into a single ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .workflow, priority: 85)
            add("mix-inspect", String(localized: "Inspect file details and compute SHA-256 checksums"), String(localized: "\"Inspect media batch summary with MyConverter\""), .privacy, priority: 78)
            add("mix-rename", String(localized: "Batch rename files with clean sequential numbering"), String(localized: "\"Batch rename files in Studio\""), .creative, priority: 65)
            return selectDiverseSuggestions(from: pool)
        }

        // 7. Video(s) only — metadata-signal-aware & category-diverse
        if vCount > 0 {
            if vCount == 1 {
                let hasAudTrack = signals.videoHasAudioTrack
                // Signal-driven prioritization (4K, 60fps+, HDR, large size, silent screen recording vs spoken video)
                if signals.isHighRes4KVideo {
                    add("v1-4k-opt", String(localized: "Optimize 4K video to crisp 1080p MP4"), String(localized: "\"Resize video to 1080p with MyConverter\""), .conversion, priority: 99)
                }
                if signals.isHighFrameRateVideo {
                    add("v1-hfr-slowmo", String(localized: "Slow down this video to smooth 0.5× slow-motion"), String(localized: "\"Slow down video in Studio\""), .creative, priority: 97)
                }
                if signals.isHDRVideo {
                    add("v1-hdr-mp4", String(localized: "Convert video to compatible MP4"), String(localized: "\"Convert video to MP4 with MyConverter\""), .conversion, priority: 96)
                }
                // File-size-aware target MB recommendation before typing
                let videoMB = Double(signals.totalBytes) / 1_048_576.0
                let smartTargetMB: Int = videoMB >= 65 ? 25 : (videoMB >= 10 && videoMB < 18 ? 8 : 10)
                if signals.hasLargeVideo || videoMB >= 10 {
                    add("v1-compress", String(localized: "Compress under \(smartTargetMB) MB for easy sharing"), String(localized: "\"Compress video under \(smartTargetMB) MB with MyConverter\""), .conversion, priority: 98)
                } else {
                    add("v1-compress", String(localized: "Compress under \(smartTargetMB) MB for easy sharing"), String(localized: "\"Compress video under \(smartTargetMB) MB with MyConverter\""), .conversion, priority: 82)
                }
                if signals.maxVideoDurationSeconds >= 25 {
                    if hasAudTrack {
                        add("v1-jumpcut", String(localized: "Automatically cut silent pauses for tight jump-cuts"), String(localized: "\"Remove silent pauses from video in Studio\""), .workflow, priority: 96)
                    } else {
                        add("v1-speed2x", String(localized: "Speed up silent screen recording to 2×"), String(localized: "\"Change video speed with MyConverter\""), .workflow, priority: 95)
                    }
                    add("v1-highlight", String(localized: "Extract a 10-second AI highlight clip"), String(localized: "\"Extract AI video highlight with Studio\""), .intelligence, priority: 92)
                    add("v1-scenes", String(localized: "Detect scene transitions and export chapter keyframes"), String(localized: "\"Detect video scenes with Studio\""), .intelligence, priority: 78)
                } else {
                    add("v1-gif", String(localized: "Convert video to an animated GIF"), String(localized: "\"Create animated GIF with MyConverter\""), .conversion, priority: hasAudTrack ? 88 : 97)
                    add("v1-boomerang", String(localized: "Create a forward-and-reverse Boomerang loop"), String(localized: "\"Create Boomerang video in Studio\""), .creative, priority: hasAudTrack ? 86 : 94)
                    if hasAudTrack {
                        add("v1-jumpcut", String(localized: "Automatically cut silent pauses for tight jump-cuts"), String(localized: "\"Remove silent pauses from video in Studio\""), .workflow, priority: 78)
                    }
                }
                if signals.hasLandscapeVideo || !signals.hasPortraitVideo {
                    add("v1-reframe", String(localized: "Reframe to 9:16 vertical with blurred background"), String(localized: "\"Reframe video to 9:16 in Studio\""), .creative, priority: signals.videoHasTalkingFace ? 99 : 95)
                    if hasAudTrack {
                        add("v1-shorts-chain", String(localized: "Cut silent pauses, reframe 9:16, and burn subtitles"), String(localized: "\"Prepare vertical Shorts video in Studio\""), .workflow, priority: signals.videoHasTalkingFace ? 98 : 91)
                    } else {
                        add("v1-reframe-compress", String(localized: "Reframe to 9:16 vertical and compress under 10 MB"), String(localized: "\"Reframe and compress video in Studio\""), .workflow, priority: 91)
                    }
                } else {
                    add("v1-reframe-169", String(localized: "Reframe to 16:9 widescreen with blurred background"), String(localized: "\"Reframe video to 16:9 in Studio\""), .creative, priority: 90)
                }
                if signals.videoHasGPSLocation {
                    add("v1-geo-gpx", String(localized: "Extract embedded GPS coordinates into an interactive route map (.gpx)"), String(localized: "\"Create GPS route map in Studio\""), .intelligence, priority: 95)
                }
                if signals.hasFullBodyPoseInVideo {
                    add("v1-body-pose", String(localized: "Analyze full-body pose & joint angles with Vision AI HUD (.mp4)"), String(localized: "\"Analyze video body pose in Studio\""), .intelligence, priority: 99)
                }
                if signals.isLongExposureCandidateVideo {
                    add("v1-long-exposure", String(localized: "Blend frames into a silky ND long-exposure photo (.png)"), String(localized: "\"Create long-exposure photo in Studio\""), .creative, priority: 96)
                    add("v1-chrono-sequence", String(localized: "Create a stroboscopic action chrono-sequence photo (.png)"), String(localized: "\"Create action chrono-sequence in Studio\""), .creative, priority: signals.hasFullBodyPoseInVideo ? 98 : 89)
                }
                if hasAudTrack {
                    add("v1-audio-haptics", String(localized: "Generate a CoreHaptics tactile vibration pattern (.ahap) from video audio"), String(localized: "\"Generate haptic pattern in Studio\""), .creative, priority: 84)
                }
                if hasAudTrack {
                    add("v1-burnsub", String(localized: "Generate subtitles and burn them onto the video"), String(localized: "\"Burn subtitles into video with Studio\""), .intelligence, priority: signals.videoHasTalkingFace ? 97 : 90)
                    add("v1-bilingual-srt", String(localized: "Create bilingual dual-language SRT subtitles with Apple Translation"), String(localized: "\"Create bilingual subtitles in Studio\""), .intelligence, priority: 89)
                    add("v1-chapters", String(localized: "Generate timestamped chapters and executive summary brief"), String(localized: "\"Generate media chapters with Studio\""), .intelligence, priority: (signals.maxVideoDurationSeconds >= 45 || signals.videoHasOnScreenText) ? 96 : 85)
                    add("v1-sub-compress", String(localized: "Burn subtitles onto the video and compress under 10 MB"), String(localized: "\"Burn subtitles and compress video in Studio\""), .conversion, priority: 86)
                    add("v1-transcribe", String(localized: "Transcribe speech and summarize key points"), String(localized: "\"Summarize video with Studio\""), .intelligence, priority: 84)
                    add("v1-audio", String(localized: "Extract MP3 audio from the video"), String(localized: "\"Extract MP3 audio with MyConverter\""), .conversion, priority: 75)
                    add("v1-mute", String(localized: "Remove audio track (mute video)"), String(localized: "\"Mute video in Studio\""), .privacy, priority: 72)
                    add("v1-sound", String(localized: "Classify sound events with Apple SoundAnalysis"), String(localized: "\"Classify audio sounds with Studio\""), .privacy, priority: 66)
                } else {
                    add("v1-thumb-pack", String(localized: "Pick top 3 sharpest hero thumbnails with Vision AI"), String(localized: "\"Generate smart video thumbnail pack in Studio\""), .intelligence, priority: 94)
                    add("v1-thumb", String(localized: "Pick the sharpest thumbnail frame with Vision AI"), String(localized: "\"Extract best video thumbnail with MyConverter\""), .intelligence, priority: 88)
                }
                if hasAudTrack {
                    add("v1-thumb-pack", String(localized: "Pick top 3 sharpest hero thumbnails with Vision AI"), String(localized: "\"Generate smart video thumbnail pack in Studio\""), .creative, priority: 89)
                    add("v1-sound-highlight", String(localized: "Detect sound events with SoundAnalysis and extract the peak highlight clip"), String(localized: "\"Extract sound event highlight clip in Studio\""), .workflow, priority: signals.maxVideoDurationSeconds >= 20 ? 91 : 80)
                }
                add("v1-vision-storyboard", String(localized: "Build an interactive Vision scene storyboard webpage (.html)"), String(localized: "\"Create interactive video storyboard in Studio\""), .creative, priority: (signals.videoHasOnScreenText || signals.isStaticScreenOrSlideVideo || signals.maxVideoDurationSeconds >= 12) ? 98 : 84)
                if !signals.isStaticScreenOrSlideVideo {
                    add("v1-film-lut", String(localized: "Extract this video's cinematic color DNA as a 3D LUT (.cube)"), String(localized: "\"Extract 3D color LUT in Studio\""), .creative, priority: signals.isHDRVideo ? 96 : 91)
                }
                add("v1-storyboard", String(localized: "Build a 6-frame storyboard contact sheet"), String(localized: "\"Create video storyboard in Studio\""), .creative, priority: hasAudTrack ? 70 : 86)
                return selectDiverseSuggestions(from: pool)
            } else if vCount == 2 {
                add("v2-merge", String(localized: "Merge these 2 videos into one seamless MP4"), String(localized: "\"Merge video clips with MyConverter\""), .workflow, priority: 95)
                add("v2-split", String(localized: "Create a side-by-side split-screen comparison video"), String(localized: "\"Create split-screen video in Studio\""), .creative, priority: 92)
                add("v2-pip", String(localized: "Overlay the second video as Picture-in-Picture"), String(localized: "\"Create Picture-in-Picture video in Studio\""), .creative, priority: 84)
                add("v2-compare", String(localized: "Compare resolution, duration, codecs, and sizes"), String(localized: "\"Compare two media files with MyConverter\""), .intelligence, priority: 88)
                add("v2-compress", String(localized: "Compress both videos under 10 MB for sharing"), String(localized: "\"Compress videos under 10 MB with MyConverter\""), .conversion, priority: 82)
                return selectDiverseSuggestions(from: pool)
            } else {
                add("vn-merge", String(localized: "Merge all \(vCount) videos into a single MP4"), String(localized: "\"Merge video clips with MyConverter\""), .workflow, priority: 96)
                add("vn-compress", String(localized: "Compress all \(vCount) videos under 10 MB"), String(localized: "\"Compress videos under 10 MB with MyConverter\""), .conversion, priority: 90)
                add("vn-reframe", String(localized: "Reframe all \(vCount) videos to 9:16 vertical"), String(localized: "\"Reframe videos to 9:16 in Studio\""), .creative, priority: 88)
                add("vn-audio", String(localized: "Extract MP3 audio from every video"), String(localized: "\"Extract MP3 audio with MyConverter\""), .intelligence, priority: 82)
                add("vn-zip", String(localized: "Bundle all \(vCount) videos into a single ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .privacy, priority: 70)
                return selectDiverseSuggestions(from: pool)
            }
        }

        // 8. Image(s) only — Vision scene/text/face/barcode/document-aware + multi-step chaining
        if iCount > 0 {
            if iCount == 1 {
                let sceneLower = (signals.detectedImageSceneLabel ?? "").lowercased()
                let isPetOrAnimal = sceneLower.contains("dog") || sceneLower.contains("cat") || sceneLower.contains("animal") || sceneLower.contains("pet")
                let isFoodScene = sceneLower.contains("food") || sceneLower.contains("meal") || sceneLower.contains("dish") || sceneLower.contains("dessert") || sceneLower.contains("coffee")
                let isOutdoorLandscape = sceneLower.contains("landscape") || sceneLower.contains("sky") || sceneLower.contains("mountain") || sceneLower.contains("beach") || sceneLower.contains("sea") || sceneLower.contains("outdoor") || sceneLower.contains("architecture")

                if signals.hasAnimatedImage {
                    add("i1-anim-frames", String(localized: "Extract key frames from this animated image as PNGs"), String(localized: "\"Extract animated image frames in Studio\""), .workflow, priority: 99)
                }
                if signals.detectedFilenameIntent == "businessCard" {
                    add("i1-vcard-intent", String(localized: "Scan business card into an Apple Contacts (.vcf) card"), String(localized: "\"Scan business card with Studio\""), .workflow, priority: 100)
                } else if signals.detectedFilenameIntent == "eventPoster" {
                    add("i1-ics-intent", String(localized: "Extract event details into an Apple Calendar (.ics) invite"), String(localized: "\"Extract calendar event with Studio\""), .workflow, priority: 100)
                } else if signals.detectedFilenameIntent == "receipt" {
                    add("i1-receipt-intent", String(localized: "Auto-scan perspective, extract text, and summarize"), String(localized: "\"Scan and summarize document in Studio\""), .workflow, priority: 100)
                }
                if signals.hasBarcodeInImage {
                    add("i1-barcode", String(localized: "Scan and decode the QR code or barcode"), String(localized: "\"Scan QR code in Studio\""), .intelligence, priority: 99)
                }
                if signals.hasTableInImage {
                    add("i1-table-detected", String(localized: "Extract table from this document into a CSV"), String(localized: "\"Extract table to CSV with Studio\""), .intelligence, priority: 100)
                    add("i1-doc-markdown", String(localized: "Convert this document into clean structured Markdown"), String(localized: "\"Convert document to structured Markdown in Studio\""), .workflow, priority: 98)
                } else if signals.hasDocumentInImage || signals.hasListInImage {
                    add("i1-doc-markdown", String(localized: "Convert this document into clean structured Markdown"), String(localized: "\"Convert document to structured Markdown in Studio\""), .workflow, priority: 98)
                    add("i1-scan-ocr", String(localized: "Auto-scan perspective, extract text, and summarize"), String(localized: "\"Scan and summarize document in Studio\""), .workflow, priority: 99)
                    add("i1-table", String(localized: "Extract table from this document into a CSV"), String(localized: "\"Extract table to CSV with Studio\""), .intelligence, priority: 94)
                }
                if signals.hasTextInImage && !signals.hasDocumentInImage {
                    add("i1-ocr-text", String(localized: "Extract all visible text and summarize it"), String(localized: "\"Extract text from this image with MyConverter\""), .intelligence, priority: 97)
                    add("i1-ui-audit", String(localized: "Audit UI design & WCAG color contrast into an interactive spec sheet (.html)"), String(localized: "\"Audit UI design screenshot in Studio\""), .intelligence, priority: 96)
                }
                if signals.hasFacesInImage {
                    add("i1-bokeh", String(localized: "Blur only the background for portrait depth"), String(localized: "\"Blur photo background in Studio\""), .creative, priority: 98)
                    add("i1-privacy-shield", String(localized: "Make photo privacy-safe: mosaic faces, redact text, and scrub GPS"), String(localized: "\"Make photos privacy-safe with Studio\""), .privacy, priority: 98)
                    add("i1-idphoto", String(localized: "Create a printable 4×6-inch 6-up ID photo sheet"), String(localized: "\"Create ID photo sheet in Studio\""), .workflow, priority: 84)
                }
                if isPetOrAnimal {
                    add("i1-pet-sticker", String(localized: "Remove background and add a white die-cut sticker border"), String(localized: "\"Create sticker PNG in Studio\""), .creative, priority: 97)
                }
                if isFoodScene {
                    add("i1-food-enhance", String(localized: "Auto-level horizon and pro-enhance color & clarity"), String(localized: "\"Auto-level and enhance photos with Studio\""), .creative, priority: 97)
                    add("i1-food-insta", String(localized: "Smart-crop to 4:5 and frame with a clean aesthetic border"), String(localized: "\"Prepare Instagram photo in Studio\""), .workflow, priority: 93)
                }
                if isOutdoorLandscape {
                    add("i1-pro-enhance", String(localized: "Auto-level horizon and pro-enhance color & clarity"), String(localized: "\"Auto-level and enhance photos with Studio\""), .creative, priority: 98)
                }
                if signals.hasTransparentPNG {
                    add("i1-vector-svg", String(localized: "Vectorize this graphic into a crisp scalable SVG (.svg)"), String(localized: "\"Vectorize image to SVG in Studio\""), .creative, priority: 100)
                    add("i1-iconset", String(localized: "Generate a multi-size App Icon & Favicon ZIP"), String(localized: "\"Create app icon set in Studio\""), .conversion, priority: 96)
                    add("i1-sticker", String(localized: "Add a white die-cut sticker border to this PNG"), String(localized: "\"Create sticker PNG in Studio\""), .creative, priority: 94)
                } else if signals.hasHighContrastFlatGraphic || signals.hasDesignOrBrandImage {
                    add("i1-vector-svg", String(localized: "Vectorize this graphic into a crisp scalable SVG (.svg)"), String(localized: "\"Vectorize image to SVG in Studio\""), .creative, priority: 99)
                } else {
                    add("i1-vector-svg", String(localized: "Vectorize this graphic into a crisp scalable SVG (.svg)"), String(localized: "\"Vectorize image to SVG in Studio\""), .creative, priority: 84)
                }
                if signals.hasCameraRAWFile {
                    if let cam = signals.detectedRAWCameraModel, !cam.isEmpty {
                        add("i1-raw-natural", String(localized: "Develop this \(cam) RAW photo in Natural Display P3 (.heic)"), String(localized: "\"Develop Camera RAW photo in Studio\""), .conversion, priority: 100)
                    } else {
                        add("i1-raw-natural", String(localized: "Develop this Camera RAW photo in Natural Display P3 (.heic)"), String(localized: "\"Develop Camera RAW photo in Studio\""), .conversion, priority: 100)
                    }
                    add("i1-raw-hdr", String(localized: "Develop Camera RAW with HDR highlight & shadow recovery (.heic)"), String(localized: "\"Recover RAW highlights in Studio\""), .creative, priority: 99)
                    add("i1-raw-warm", String(localized: "Develop Camera RAW with Filmic Warm color grade (.heic)"), String(localized: "\"Develop warm filmic RAW in Studio\""), .creative, priority: 96)
                }
                if signals.hasTicketOrBoardingPassSignal {
                    add("i1-wallet-pass", String(localized: "Turn this ticket into an interactive Apple Wallet pass (.pkpass)"), String(localized: "\"Create Apple Wallet pass in Studio\""), .workflow, priority: 100)
                }
                if signals.hasInvisibleImageSeal {
                    let author = signals.detectedImageSealAuthor ?? "Studio"
                    add("i1-verify-seal", String(localized: "Verify & read embedded invisible provenance seal (by \(author))"), String(localized: "\"Verify invisible image watermark in Studio\""), .privacy, priority: 100)
                } else {
                    add("i1-embed-seal", String(localized: "Embed an invisible SHA-256 copyright seal inside this PNG"), String(localized: "\"Embed invisible watermark seal in Studio\""), .privacy, priority: 84)
                }
                if let animal = signals.detectedAnimalSubject {
                    add("i1-pet-sticker", String(localized: "Turn this \(animal) photo into a die-cut transparent messaging sticker"), String(localized: "\"Create pet sticker PNG in Studio\""), .creative, priority: 99)
                }
                if signals.hasDocumentInImage || signals.detectedFilenameIntent == "receipt" {
                    add("i1-table-xlsx", String(localized: "Extract table or receipt data into a styled Excel workbook (.xlsx)"), String(localized: "\"Create Excel workbook in Studio\""), .conversion, priority: 95)
                }
                if signals.hasCameraEXIFTelemetry || (!signals.hasScreenshotLikeImage && !signals.hasDocumentInImage) {
                    add("i1-film-lut", String(localized: "Extract this photo's film color DNA as a 3D LUT (.cube)"), String(localized: "\"Extract 3D color LUT in Studio\""), .creative, priority: signals.hasCameraEXIFTelemetry ? 98 : 88)
                    add("i1-swatch-ase", String(localized: "Extract an AI-named Adobe Swatch color palette (.ase)"), String(localized: "\"Extract Adobe Swatch palette in Studio\""), .creative, priority: (signals.hasDesignOrBrandImage || signals.isHighAestheticPhoto) ? 97 : 86)
                    add("i1-dynamic-wallpaper", String(localized: "Build a macOS Light/Dark Dynamic Appearance Wallpaper (.heic)"), String(localized: "\"Create dynamic wallpaper in Studio\""), .creative, priority: signals.isHighAestheticPhoto ? 99 : 87)
                }
                if signals.hasFullBodyPoseInImage {
                    add("i1-body-pose", String(localized: "Analyze \(signals.detectedBodyPoseJointCount)-joint body pose & angles with Vision AI HUD (.png)"), String(localized: "\"Analyze photo body pose in Studio\""), .intelligence, priority: 100)
                }
                if let bcHint = signals.detectedBarcodePayloadHint {
                    add("i1-barcode-decoded", String(localized: "Scan & decode full QR/barcode data (\(bcHint))"), String(localized: "\"Scan barcode in Studio\""), .intelligence, priority: 100)
                }
                if signals.isBlurryOrSoftPhoto {
                    add("i1-blur-sharpen", String(localized: "Upscale 2× and denoise to sharpen soft focus"), String(localized: "\"Upscale and denoise image in Studio\""), .conversion, priority: 100)
                }
                if signals.isPanoramaImage {
                    add("i1-carousel-split", String(localized: "Split this wide image into a 3-slide Instagram carousel"), String(localized: "\"Split image into carousel tiles in Studio\""), .creative, priority: 97)
                }
                if signals.hasScreenshotLikeImage {
                    add("i1-mockup", String(localized: "Frame this screenshot in a clean presentation mockup"), String(localized: "\"Create screenshot mockup in Studio\""), .creative, priority: 98)
                    add("i1-trim-margins", String(localized: "Auto-trim uniform outer margins tightly around content"), String(localized: "\"Auto-trim image margins in Studio\""), .workflow, priority: 95)
                    add("i1-table", String(localized: "Extract table from this screenshot into a CSV"), String(localized: "\"Extract table to CSV with Studio\""), .workflow, priority: 92)
                    add("i1-ocr", String(localized: "Extract all visible text and summarize it"), String(localized: "\"Extract text from this image with MyConverter\""), .intelligence, priority: 96)
                } else {
                    add("i1-nobg", String(localized: "Remove the background as a transparent PNG"), String(localized: "\"Remove image background with MyConverter\""), .intelligence, priority: 94)
                    add("i1-pro-enhance-std", String(localized: "Auto-level horizon and pro-enhance color & clarity"), String(localized: "\"Auto-level and enhance photos with Studio\""), .creative, priority: signals.isLowLightOrFlatPhoto ? 99 : 92)
                    add("i1-depth-cover", String(localized: "Turn this photo into a depth-layered magazine cover poster"), String(localized: "\"Create depth-layered cover poster in Studio\""), .creative, priority: signals.hasFacesInImage ? 96 : 88)
                    add("i1-depth-parallax-mp4", String(localized: "Bring this photo to life as a 2.5D neural depth-parallax video (.mp4)"), String(localized: "\"Create 2.5D depth-parallax video in Studio\""), .creative, priority: signals.hasFacesInImage ? 100 : 96)
                    add("i1-spatial-usdz", String(localized: "Turn this photo into an interactive 3D AR model (.usdz)"), String(localized: "\"Create 3D AR spatial model in Studio\""), .creative, priority: signals.hasFacesInImage ? 99 : 95)
                    add("i1-spatial-3d", String(localized: "Turn this photo into an interactive 3D spatial depth card (.html)"), String(localized: "\"Create 3D spatial photo card in Studio\""), .creative, priority: signals.hasFacesInImage ? 94 : 89)
                    add("i1-product-packshot", String(localized: "Turn this into a studio product packshot with grounded shadow"), String(localized: "\"Create product studio packshot in Studio\""), .workflow, priority: signals.isSquareImage ? 95 : 90)
                    add("i1-bokeh", String(localized: "Blur only the background for portrait depth"), String(localized: "\"Blur photo background in Studio\""), .creative, priority: 87)
                    if signals.hasTextInImage {
                        add("i1-ocr", String(localized: "Extract all visible text and summarize it"), String(localized: "\"Extract text from this image with MyConverter\""), .intelligence, priority: 90)
                    }
                }
                if signals.hasLowResImage {
                    add("i1-upscale", String(localized: "Upscale 2× and denoise for sharper detail"), String(localized: "\"Upscale and denoise image in Studio\""), .conversion, priority: 97)
                } else {
                    add("i1-webp", String(localized: "Convert and optimize image to lightweight WebP"), String(localized: "\"Convert images to WebP with MyConverter\""), .conversion, priority: signals.isUltraHighResImage ? 96 : 88)
                    add("i1-upscale", String(localized: "Upscale 2× and denoise for sharper detail"), String(localized: "\"Upscale and denoise image in Studio\""), .conversion, priority: 78)
                }
                if signals.isTiltedHorizon {
                    add("i1-tilted-level", String(localized: "Auto-level horizon and pro-enhance color & clarity"), String(localized: "\"Auto-level and enhance photos with Studio\""), .creative, priority: 99)
                }
                if signals.hasActualGPS {
                    add("i1-exif-scrub", String(localized: "Scrub GPS location & EXIF metadata for privacy"), String(localized: "\"Strip image metadata with MyConverter\""), .privacy, priority: 99)
                    add("i1-geo-gpx", String(localized: "Map photo GPS coordinates into an interactive Apple Maps route (.gpx)"), String(localized: "\"Create GPS route map in Studio\""), .workflow, priority: 96)
                    add("i1-exif-inspect", String(localized: "Inspect camera EXIF, lens, exposure, and GPS details"), String(localized: "\"Inspect photo EXIF metadata in Studio\""), .intelligence, priority: 90)
                    add("i1-film-date", String(localized: "Stamp a retro 35mm film camera date in the corner"), String(localized: "\"Stamp retro film date on photo in Studio\""), .creative, priority: 85)
                } else if signals.hasImageWithGPSOrEXIF {
                    add("i1-exif-scrub", String(localized: "Scrub GPS location & EXIF metadata for privacy"), String(localized: "\"Strip image metadata with MyConverter\""), .privacy, priority: 92)
                    add("i1-exif-inspect", String(localized: "Inspect camera EXIF, lens, exposure, and GPS details"), String(localized: "\"Inspect photo EXIF metadata in Studio\""), .intelligence, priority: 88)
                    add("i1-film-date", String(localized: "Stamp a retro 35mm film camera date in the corner"), String(localized: "\"Stamp retro film date on photo in Studio\""), .creative, priority: 85)
                }
                add("i1-privacy", String(localized: "Make photo privacy-safe: mosaic faces, redact text, and scrub GPS"), String(localized: "\"Make photos privacy-safe with Studio\""), .privacy, priority: 89)
                add("i1-separate-subjects", String(localized: "Separate each foreground subject into individual transparent PNGs"), String(localized: "\"Separate photo subjects with Vision in Studio\""), .intelligence, priority: signals.hasMultipleSubjectsInImage ? 98 : 86)
                add("i1-depth-bokeh", String(localized: "Apply cinematic portrait bokeh depth blur with Vision"), String(localized: "\"Apply cinematic depth bokeh in Studio\""), .creative, priority: signals.hasFacesInImage ? 97 : 86)
                add("i1-studio-backdrop", String(localized: "Place subject onto a studio-lit gradient backdrop"), String(localized: "\"Apply studio lighting backdrop in Studio\""), .creative, priority: signals.hasFacesInImage ? 96 : 87)
                add("i1-color-pop", String(localized: "Keep subject in vivid color with a monochrome background"), String(localized: "\"Apply selective color pop in Studio\""), .creative, priority: signals.hasFacesInImage ? 93 : 85)
                add("i1-social-pack", String(localized: "Generate a 4-aspect social crop pack (1:1, 4:5, 9:16, 16:9)"), String(localized: "\"Create social media crop pack in Studio\""), .creative, priority: signals.hasFacesInImage ? 94 : 88)
                if signals.hasDocumentInImage || signals.hasTableInImage || signals.detectedFilenameIntent == "receipt" || signals.hasReceiptOrExpenseBatch {
                    add("i1-expense-csv", String(localized: "Extract receipts and invoices into an expense ledger CSV"), String(localized: "\"Extract expense ledger CSV with Studio\""), .workflow, priority: signals.hasReceiptOrExpenseBatch ? 100 : 94)
                    add("i1-doc-json", String(localized: "Extract structured fields and items into clean JSON"), String(localized: "\"Extract structured JSON data with Studio\""), .intelligence, priority: 99)
                    add("i1-clean-scan", String(localized: "Remove shadows and enhance into a crisp clean scan"), String(localized: "\"Enhance clean document scan in Studio\""), .workflow, priority: 98)
                    add("i1-study-html", String(localized: "Turn this into an interactive flashcard & quiz study guide"), String(localized: "\"Create interactive study sheet in Studio\""), .creative, priority: 90)
                } else {
                    add("i1-clean-scan", String(localized: "Remove shadows and enhance into a crisp clean scan"), String(localized: "\"Enhance clean document scan in Studio\""), .workflow, priority: 81)
                }
                add("i1-playground-remix", String(localized: "Remix this photo into an illustration with Image Playground"), String(localized: "\"Create artwork with Image Playground in Studio\""), .creative, priority: 84)
                add("i1-quality", String(localized: "Score photo aesthetics, composition, and quality with Vision"), String(localized: "\"Analyze photo quality with Vision in Studio\""), .intelligence, priority: 85)
                add("i1-trim-margins-any", String(localized: "Auto-trim uniform outer margins tightly around content"), String(localized: "\"Auto-trim image margins in Studio\""), .workflow, priority: 83)
                add("i1-scan", String(localized: "Auto-scan and perspective-straighten this document"), String(localized: "\"Scan document photo in Studio\""), .workflow, priority: 82)
                add("i1-polaroid", String(localized: "Frame this photo as a vintage Polaroid print card"), String(localized: "\"Create Polaroid frame in Studio\""), .creative, priority: 79)
                add("i1-sticker", String(localized: "Create a white-bordered die-cut sticker PNG"), String(localized: "\"Create sticker PNG in Studio\""), .creative, priority: 76)
                add("i1-brand-color-system", String(localized: "Build an interactive brand color system & WCAG style guide (.html)"), String(localized: "\"Create brand color system in Studio\""), .creative, priority: signals.hasDesignOrBrandImage ? 99 : 84)
                add("i1-palette", String(localized: "Extract the dominant color palette with HEX codes"), String(localized: "\"Extract color palette in Studio\""), .creative, priority: 72)
                return selectDiverseSuggestions(from: pool)
            } else if iCount == 2 {
                if signals.hasLightDarkWallpaperPair {
                    add("i2-dynamic-wallpaper", String(localized: "Combine Light & Dark photos into a macOS Dynamic Wallpaper (.heic)"), String(localized: "\"Create dynamic Light Dark wallpaper in Studio\""), .creative, priority: 100)
                }
                if signals.hasBeforeAfterPhotoPair {
                    add("i2-wipe-video", String(localized: "Create a Vision-aligned Before & After liquid wipe reveal video (.mp4)"), String(localized: "\"Create before and after wipe video in Studio\""), .creative, priority: 100)
                }
                add("i2-beforeafter", String(localized: "Create a side-by-side before & after comparison"), String(localized: "\"Create before and after comparison in Studio\""), .creative, priority: 96)
                add("i2-lut-transfer", String(localized: "Transfer the film color grade from the second photo onto the first"), String(localized: "\"Transfer photo color grade with 3D LUT in Studio\""), .creative, priority: 95)
                if signals.hasActualGPS || signals.hasTravelGeoPhotoBatch {
                    add("i2-geo-gpx", String(localized: "Map photo GPS coordinates into an interactive Apple Maps route (.gpx)"), String(localized: "\"Create GPS route map in Studio\""), .workflow, priority: 99)
                }
                add("i2-travel-journal", String(localized: "Build an interactive travel photo map & journal webpage (.html)"), String(localized: "\"Create travel photo journal in Studio\""), .creative, priority: signals.hasTravelGeoPhotoBatch ? 98 : 84)
                add("i2-pdf", String(localized: "Combine these 2 images into a single PDF"), String(localized: "\"Combine these photos into a PDF with MyConverter\""), .conversion, priority: 92)
                add("i2-stitch", String(localized: "Stitch these 2 images vertically into one strip"), String(localized: "\"Stitch images vertically in Studio\""), .workflow, priority: 86)
                add("i2-nobg", String(localized: "Remove backgrounds from both images"), String(localized: "\"Remove image background with MyConverter\""), .intelligence, priority: 88)
                add("i2-privacy", String(localized: "Scrub GPS & EXIF metadata from both photos"), String(localized: "\"Strip image metadata with MyConverter\""), .privacy, priority: 76)
                return selectDiverseSuggestions(from: pool)
            } else {
                if signals.hasTravelGeoPhotoBatch {
                    add("in-geo-gpx", String(localized: "Map photo GPS coordinates into an interactive Apple Maps route (.gpx)"), String(localized: "\"Create GPS route map in Studio\""), .workflow, priority: 100)
                    add("in-travel-journal", String(localized: "Build an interactive travel photo map & journal webpage (.html)"), String(localized: "\"Create travel photo journal in Studio\""), .creative, priority: 99)
                }
                if signals.hasMixedImageFormats {
                    add("in-unify-webp", String(localized: "Standardize all \(iCount) images to lightweight WebP"), String(localized: "\"Convert images to WebP with MyConverter\""), .conversion, priority: 98)
                }
                if signals.hasMixedImageOrientations {
                    add("in-unify-ratio", String(localized: "Unify all \(iCount) photos to a consistent 4:5 aspect ratio"), String(localized: "\"Smart crop images to 4:5 in Studio\""), .workflow, priority: 96)
                }
                if signals.hasMotionBurstImages || signals.hasBurstPhotoBatch {
                    add("in-long-exposure", String(localized: "Stack all \(iCount) aligned photos into a silky ND long-exposure (.png)"), String(localized: "\"Create long-exposure photo in Studio\""), .creative, priority: 100)
                    add("in-light-trails", String(localized: "Blend all \(iCount) photos into glowing neon light trails (.png)"), String(localized: "\"Create light-trails photo in Studio\""), .creative, priority: 96)
                    add("in-chrono", String(localized: "Composite a stroboscopic action chrono-sequence photo (.png)"), String(localized: "\"Create action chrono-sequence in Studio\""), .creative, priority: 95)
                }
                add("in-pdf", String(localized: "Combine all \(iCount) images into a single PDF"), String(localized: "\"Combine these photos into a PDF with MyConverter\""), .conversion, priority: 95)
                add("in-best", String(localized: "Pick the best photos and remove similar duplicates"), String(localized: "\"Pick best photos in Studio\""), .intelligence, priority: signals.hasBurstPhotoBatch ? 99 : 94)
                add("in-collage", String(localized: "Make a photo collage from all \(iCount) images"), String(localized: "\"Make a photo collage in Studio\""), .creative, priority: signals.hasMixedImageOrientations ? 95 : 90)
                add("in-slideshow", String(localized: "Turn these \(iCount) photos into a slideshow video"), String(localized: "\"Create a photo slideshow video in Studio\""), .creative, priority: 84)
                add("in-contactsheet", String(localized: "Create a printable 2×2 contact sheet PDF"), String(localized: "\"Create photo contact sheet PDF in Studio\""), .workflow, priority: 82)
                add("in-gif", String(localized: "Turn these \(iCount) images into an animated GIF"), String(localized: "\"Create animated GIF from images in Studio\""), .conversion, priority: 76)
                add("in-privacy", String(localized: "Scrub GPS & EXIF metadata from all \(iCount) photos"), String(localized: "\"Strip image metadata with MyConverter\""), .privacy, priority: 80)
                return selectDiverseSuggestions(from: pool)
            }
        }

        // 9. Audio only — duration-aware & intent-aware & category-diverse
        if aCount > 0 {
            if aCount == 1 {
                if signals.isLikelyMusicOrInstrumental {
                    if signals.hasCenterPannedVocals {
                        add("a1-stem-separate", String(localized: "Separate vocals and karaoke instrumental stems (.m4a)"), String(localized: "\"Separate audio vocals and instrumental in Studio\""), .intelligence, priority: 100)
                    }
                    if let key = signals.estimatedMusicalKey {
                        add("a1-audio-midi", String(localized: "Transcribe melody & chords into editable MIDI (.mid) (\(key))"), String(localized: "\"Transcribe audio to MIDI in Studio\""), .creative, priority: 100)
                    } else {
                        add("a1-audio-midi", String(localized: "Transcribe melody & chords into an editable MIDI score (.mid)"), String(localized: "\"Transcribe audio to MIDI in Studio\""), .creative, priority: 97)
                    }
                    add("a1-musicxml", String(localized: "Transcribe melody into engraved MusicXML sheet music (.musicxml)"), String(localized: "\"Transcribe audio to MusicXML in Studio\""), .creative, priority: signals.isMelodicMusic ? 99 : 92)
                    add("a1-spatial-8d", String(localized: "Transform into immersive 3D Spatial 8D binaural audio (.m4a)"), String(localized: "\"Render 3D spatial 8D audio in Studio\""), .creative, priority: 98)
                    add("a1-haptics-ahap", String(localized: "Generate a CoreHaptics tactile vibration pattern (.ahap) from this beat"), String(localized: "\"Generate haptic pattern in Studio\""), .creative, priority: signals.isHapticFriendlyAudio ? 100 : 94)
                    add("a1-master-lufs", String(localized: "Master this track to -14 LUFS with studio EQ & true-peak limiter (.m4a)"), String(localized: "\"Master audio track in Studio\""), .conversion, priority: 98)
                    add("a1-lofi-vinyl", String(localized: "Remix into warm Lo-Fi Vinyl aesthetic with subtle crackle (.m4a)"), String(localized: "\"Transform audio to Lo-Fi Vinyl in Studio\""), .creative, priority: 93)
                    add("a1-lyric-video", String(localized: "Transcribe & render a Liquid Glass synced lyric video (.mp4)"), String(localized: "\"Create synced lyric video in Studio\""), .workflow, priority: signals.hasCenterPannedVocals ? 96 : 86)
                    if signals.estimatedAudioBPM > 0 {
                        add("a1-beat-visualizer", String(localized: "Create a \(signals.estimatedAudioBPM) BPM beat-synced spectrum visualizer video (.mp4)"), String(localized: "\"Create beat-synced visualizer video in Studio\""), .creative, priority: 99)
                    } else {
                        add("a1-beat-visualizer", String(localized: "Create a beat-synced 32-band FFT music visualizer video (.mp4)"), String(localized: "\"Create beat-synced visualizer video in Studio\""), .creative, priority: 96)
                    }
                    add("a1-ringtone-music", String(localized: "Create a 30-second iPhone ringtone (.m4r)"), String(localized: "\"Create iPhone ringtone in Studio\""), .workflow, priority: 99)
                    add("a1-waveform-music", String(localized: "Render a waveform poster MP4 video"), String(localized: "\"Create waveform video in Studio\""), .creative, priority: 95)
                    add("a1-loudness-music", String(localized: "Analyze LUFS loudness, True Peak, and 3-band frequency spectrum"), String(localized: "\"Analyze audio loudness and spectrum in Studio\""), .intelligence, priority: 97)
                    add("a1-sound-highlight-music", String(localized: "Detect sound events with SoundAnalysis and extract the peak highlight clip"), String(localized: "\"Extract sound event highlight clip in Studio\""), .workflow, priority: 94)
                    add("a1-clean-music", String(localized: "Trim silence and normalize audio loudness"), String(localized: "\"Normalize audio loudness in Studio\""), .conversion, priority: 92)
                } else if signals.detectedFilenameIntent == "meeting" {
                    add("a1-meeting-intent", String(localized: "Transcribe and turn into structured meeting notes"), String(localized: "\"Create meeting notes with Studio\""), .intelligence, priority: 100)
                    add("a1-kanban-board", String(localized: "Turn this into an interactive Kanban action board (.html)"), String(localized: "\"Create Kanban action board in Studio\""), .workflow, priority: 97)
                    add("a1-twohost-podcast", String(localized: "Turn this recording into a two-host AI podcast discussion (.m4a)"), String(localized: "\"Create two-host AI podcast in Studio\""), .creative, priority: 96)
                    add("a1-study-intent", String(localized: "Transcribe recording and build a study guide with quiz"), String(localized: "\"Create study guide from audio in Studio\""), .workflow, priority: 92)
                } else if signals.maxAudioDurationSeconds >= 45 {
                    add("a1-notes", String(localized: "Transcribe and turn into structured meeting notes"), String(localized: "\"Create meeting notes with Studio\""), .intelligence, priority: 98)
                    add("a1-kanban-board", String(localized: "Turn this into an interactive Kanban action board (.html)"), String(localized: "\"Create Kanban action board in Studio\""), .workflow, priority: 94)
                    add("a1-twohost-podcast", String(localized: "Turn this recording into a two-host AI podcast discussion (.m4a)"), String(localized: "\"Create two-host AI podcast in Studio\""), .creative, priority: 95)
                    add("a1-split", String(localized: "Split this long audio into 3 equal-length parts"), String(localized: "\"Split audio in Studio\""), .workflow, priority: 86)
                } else {
                    if signals.estimatedAudioBPM > 0 {
                        add("a1-beat-visualizer", String(localized: "Create a \(signals.estimatedAudioBPM) BPM beat-synced spectrum visualizer video (.mp4)"), String(localized: "\"Create beat-synced visualizer video in Studio\""), .creative, priority: 97)
                    }
                    add("a1-ringtone", String(localized: "Create a 30-second iPhone ringtone (.m4r)"), String(localized: "\"Create iPhone ringtone in Studio\""), .workflow, priority: 96)
                    add("a1-notes", String(localized: "Transcribe and turn into structured meeting notes"), String(localized: "\"Create meeting notes with Studio\""), .intelligence, priority: 90)
                }
                if !signals.isLikelyMusicOrInstrumental {
                    add("a1-voice-clarity", String(localized: "Enhance spoken voice clarity and filter background rumble"), String(localized: "\"Enhance voice clarity in Studio\""), .creative, priority: (signals.isQuietAudio || signals.isMonoVoiceAudio) ? 99 : 95)
                    add("a1-bilingual-srt", String(localized: "Create bilingual dual-language SRT subtitles with Apple Translation"), String(localized: "\"Create bilingual subtitles in Studio\""), .intelligence, priority: signals.isMonoVoiceAudio ? 91 : 85)
                    add("a1-podcast-shownotes", String(localized: "Build an interactive podcast show notes & transcript webpage (.html)"), String(localized: "\"Create podcast show notes in Studio\""), .intelligence, priority: (signals.hasMultiSpeakerOrInterviewAudio || signals.isLongPodcastOrLectureAudio) ? 99 : 90)
                    add("a1-audiogram", String(localized: "Turn the standout quote into an animated audiogram video"), String(localized: "\"Create audiogram quote video in Studio\""), .creative, priority: signals.isLongPodcastOrLectureAudio ? 98 : 92)
                    add("a1-srt", String(localized: "Generate timestamped SRT subtitles from this audio"), String(localized: "\"Generate SRT from audio in Studio\""), .intelligence, priority: 84)
                }
                add("a1-loudness-spectrum", String(localized: "Analyze LUFS loudness, True Peak, and 3-band frequency spectrum"), String(localized: "\"Analyze audio loudness and spectrum in Studio\""), .intelligence, priority: signals.isQuietAudio ? 92 : 89)
                add("a1-podcast", String(localized: "Trim silence, normalize loudness, and export clean MP3"), String(localized: "\"Master podcast audio in Studio\""), .conversion, priority: signals.hasLongLeadingSilence ? 98 : 94)
                add("a1-clean", String(localized: "Trim silence and normalize audio loudness"), String(localized: "\"Normalize audio loudness in Studio\""), .conversion, priority: (signals.hasLongLeadingSilence || signals.isQuietAudio) ? 99 : 90)
                if signals.isLosslessAudio {
                    add("a1-lossless-opt", String(localized: "Convert audio to MP3 or lossless FLAC"), String(localized: "\"Convert audio with MyConverter\""), .conversion, priority: 96)
                    add("a1-spectrogram-verify", String(localized: "Verify true lossless quality with a forensic FFT spectrogram (.png)"), String(localized: "\"Analyze audio spectrogram in Studio\""), .intelligence, priority: 99)
                } else {
                    add("a1-spectrogram", String(localized: "Render a forensic FFT acoustic spectrogram & cutoff audit (.png)"), String(localized: "\"Analyze audio spectrogram in Studio\""), .intelligence, priority: 87)
                }
                add("a1-sound-highlight", String(localized: "Detect sound events with SoundAnalysis and extract the peak highlight clip"), String(localized: "\"Extract sound event highlight clip in Studio\""), .workflow, priority: signals.maxAudioDurationSeconds >= 20 ? 93 : 82)
                add("a1-waveform", String(localized: "Render a waveform poster MP4 video"), String(localized: "\"Create waveform video in Studio\""), .creative, priority: 88)
                if !signals.isLikelyMusicOrInstrumental {
                    if signals.hasCenterPannedVocals {
                        add("a1-stem-separate", String(localized: "Separate vocals and karaoke instrumental stems (.m4a)"), String(localized: "\"Separate audio vocals and instrumental in Studio\""), .workflow, priority: 95)
                    }
                    if signals.isMelodicMusic {
                        add("a1-audio-midi", String(localized: "Transcribe melody & chords into an editable MIDI score (.mid)"), String(localized: "\"Transcribe audio to MIDI in Studio\""), .creative, priority: 93)
                    }
                    add("a1-spatial-8d", String(localized: "Transform into immersive 3D Spatial 8D binaural audio (.m4a)"), String(localized: "\"Render 3D spatial 8D audio in Studio\""), .creative, priority: 86)
                    if signals.isHapticFriendlyAudio {
                        add("a1-haptics-ahap", String(localized: "Generate a CoreHaptics tactile vibration pattern (.ahap)"), String(localized: "\"Generate haptic pattern in Studio\""), .creative, priority: 95)
                    }
                    add("a1-broadcast-master", String(localized: "Master voice with Broadcast Radio EQ & -14 LUFS limiter (.m4a)"), String(localized: "\"Master audio track in Studio\""), .conversion, priority: 92)
                }
                add("a1-speed15", String(localized: "Speed up this audio to 1.5× for faster listening"), String(localized: "\"Change audio speed in Studio\""), .workflow, priority: 82)
                add("a1-sound", String(localized: "Detect and timestamp sound events with SoundAnalysis"), String(localized: "\"Classify audio sounds with Studio\""), .privacy, priority: 80)
                add("a1-wf-png", String(localized: "Render a high-res audio waveform artwork PNG"), String(localized: "\"Render audio waveform PNG in Studio\""), .creative, priority: 74)
                add("a1-flac", String(localized: "Convert audio to MP3 or lossless FLAC"), String(localized: "\"Convert audio with MyConverter\""), .conversion, priority: 76)
                return selectDiverseSuggestions(from: pool)
            } else if aCount == 2 {
                add("a2-crossfade", String(localized: "Merge these 2 audio clips with a smooth crossfade"), String(localized: "\"Merge audio clips in Studio\""), .creative, priority: 95)
                add("a2-transcribe", String(localized: "Transcribe and summarize both audio recordings"), String(localized: "\"Summarize audio files in Studio\""), .intelligence, priority: 92)
                add("a2-normalize", String(localized: "Normalize loudness for both audio files"), String(localized: "\"Normalize audio loudness in Studio\""), .workflow, priority: 86)
                add("a2-flac", String(localized: "Convert both audio files to lossless FLAC"), String(localized: "\"Convert audio to FLAC with MyConverter\""), .conversion, priority: 84)
                return selectDiverseSuggestions(from: pool)
            } else {
                add("an-merge", String(localized: "Merge all \(aCount) audio files into one M4A"), String(localized: "\"Merge audio clips in Studio\""), .workflow, priority: 95)
                add("an-normalize", String(localized: "Normalize loudness for all \(aCount) audio files"), String(localized: "\"Normalize audio loudness in Studio\""), .conversion, priority: 90)
                add("an-transcribe", String(localized: "Transcribe and summarize all recordings"), String(localized: "\"Summarize audio recordings in Studio\""), .intelligence, priority: 92)
                add("an-flac", String(localized: "Convert all \(aCount) audio files to lossless FLAC"), String(localized: "\"Convert audio to FLAC with MyConverter\""), .creative, priority: 80)
                return selectDiverseSuggestions(from: pool)
            }
        }

        // 10. PDF document(s) — locked/scanned/page-count/language aware & category-diverse
        if pCount > 0 {
            if pCount == 1 {
                let topicSet = Set(signals.semanticTopicTags)
                if signals.detectedFilenameIntent == "contract" || topicSet.contains("contract") || topicSet.contains("legal") {
                    add("p1-contract-audit", String(localized: "Audit this document for key risks, deadlines, and action items"), String(localized: "\"Audit document risks with Studio\""), .intelligence, priority: 100)
                    add("p1-contract-metrics", String(localized: "Analyze word count, reading time, entities, and keywords"), String(localized: "\"Analyze document metrics in Studio\""), .workflow, priority: 98)
                    add("p1-contract-redact", String(localized: "Redact emails, phone numbers, and personal info safely"), String(localized: "\"Redact sensitive info in Studio\""), .privacy, priority: 97)
                }
                if topicSet.contains("study") || topicSet.contains("lecture") || topicSet.contains("research") {
                    add("p1-topic-study-html", String(localized: "Turn this into an interactive flashcard & quiz study guide"), String(localized: "\"Create interactive study sheet in Studio\""), .creative, priority: 99)
                    add("p1-topic-flashcards", String(localized: "Create printable Q&A study flashcards from this PDF"), String(localized: "\"Create flashcards PDF with Studio\""), .creative, priority: 95)
                }
                if topicSet.contains("event") || topicSet.contains("travel") || signals.hasDatesOrScheduleInDocument {
                    add("p1-topic-ics", String(localized: "Extract event details into an Apple Calendar (.ics) invite"), String(localized: "\"Extract calendar event with Studio\""), .workflow, priority: 99)
                }
                if signals.hasContactDetailsInDocument {
                    add("p1-contact-vcard", String(localized: "Extract contact details into an Apple Contacts (.vcf) card"), String(localized: "\"Create contact card in Studio\""), .workflow, priority: 97)
                }
                if topicSet.contains("invoice") || topicSet.contains("receipt") || topicSet.contains("finance") {
                    add("p1-topic-markdown", String(localized: "Convert this document into clean structured Markdown"), String(localized: "\"Convert document to structured Markdown in Studio\""), .workflow, priority: 97)
                }
                if signals.hasLockedPDF {
                    add("p1-unlock", String(localized: "Unlock this password-protected PDF"), String(localized: "\"Unlock PDF in Studio\""), .privacy, priority: 99)
                }
                if signals.hasSensitivePIIInDocument {
                    add("p1-pii-redact", String(localized: "Redact emails, phone numbers, and personal info safely"), String(localized: "\"Redact sensitive info in Studio\""), .privacy, priority: 98)
                }
                if signals.hasScannedPDF {
                    add("p1-searchable", String(localized: "Make this scanned PDF text-searchable with Vision OCR"), String(localized: "\"Make scanned PDF searchable with Studio\""), .intelligence, priority: 99)
                    add("p1-scan-md", String(localized: "Convert this document into clean structured Markdown"), String(localized: "\"Convert document to structured Markdown in Studio\""), .workflow, priority: 96)
                    add("p1-scan-sum", String(localized: "OCR this scanned PDF and summarize key points"), String(localized: "\"OCR and summarize PDF in Studio\""), .workflow, priority: 94)
                    add("p1-table", String(localized: "Extract tables from this scanned PDF into CSV"), String(localized: "\"Extract table to CSV with Studio\""), .workflow, priority: 90)
                } else {
                    add("p1-summarize", String(localized: "Summarize the key points of this PDF"), String(localized: "\"Summarize this PDF in Studio\""), .intelligence, priority: 96)
                    add("p1-json", String(localized: "Extract structured fields and items into clean JSON"), String(localized: "\"Extract structured JSON data with Studio\""), .workflow, priority: (topicSet.contains("invoice") || topicSet.contains("receipt") || topicSet.contains("finance")) ? 99 : 85)
                    add("p1-content-tags", String(localized: "Extract semantic topics and search tags with Apple Intelligence"), String(localized: "\"Extract topics and tags in Studio\""), .intelligence, priority: 84)
                    add("p1-doc-md", String(localized: "Convert this document into clean structured Markdown"), String(localized: "\"Convert document to structured Markdown in Studio\""), .workflow, priority: 83)
                    if let docLang = signals.detectedDocumentLanguage {
                        let targetLangName = Self.preferredTranslationTargetDisplayName(forDetectedDocLanguage: docLang)
                        add("p1-translate-adaptive", String(localized: "Translate this PDF naturally into \(targetLangName)"), String(localized: "\"Translate PDF in Studio\""), .intelligence, priority: signals.hasForeignLanguageDocument ? 100 : 95)
                    }
                    add("p1-searchable", String(localized: "Make this PDF text-searchable with Vision OCR"), String(localized: "\"Make scanned PDF searchable with Studio\""), .intelligence, priority: 74)
                }
                let adaptiveSlideCount = signals.maxPDFPages >= 10 ? 8 : (signals.maxPDFPages >= 4 ? 5 : 4)
                if signals.maxPDFPages >= 4 {
                    add("p1-slides", String(localized: "Turn this PDF into a \(adaptiveSlideCount)-slide 16:9 presentation deck"), String(localized: "\"Create slide deck with Studio\""), .creative, priority: 94)
                    add("p1-handout", String(localized: "Arrange into a compact 2-up landscape handout PDF"), String(localized: "\"Create 2-up handout PDF in Studio\""), .workflow, priority: 84)
                    add("p1-flashcards", String(localized: "Create printable Q&A study flashcards from this PDF"), String(localized: "\"Create flashcards PDF with Studio\""), .creative, priority: 80)
                } else {
                    add("p1-slides", String(localized: "Turn this PDF into a \(adaptiveSlideCount)-slide 16:9 presentation deck"), String(localized: "\"Create slide deck with Studio\""), .creative, priority: 88)
                }
                if signals.hasTicketOrBoardingPassSignal {
                    add("p1-wallet-pass", String(localized: "Turn this ticket into an interactive Apple Wallet pass (.pkpass)"), String(localized: "\"Create Apple Wallet pass in Studio\""), .workflow, priority: 100)
                }
                add("p1-anki-deck", String(localized: "Build an Anki spaced-repetition flashcard deck (.apkg) from this PDF"), String(localized: "\"Create Anki flashcard deck in Studio\""), .workflow, priority: signals.maxPDFPages >= 3 ? 97 : 91)
                add("p1-to-docx", String(localized: "Convert this PDF into an editable styled Word document (.docx)"), String(localized: "\"Convert PDF to Word DOCX in Studio\""), .conversion, priority: 96)
                if signals.hasScannedPDF && signals.maxPDFPages >= 2 {
                    add("p1-to-cbz", String(localized: "Repackage PDF pages into a swipeable .cbz comic book archive"), String(localized: "\"Publish CBZ comic archive in Studio\""), .creative, priority: 93)
                }
                add("p1-vault-lock", String(localized: "Encrypt this file inside a zero-knowledge AES-256 vault (.myvault)"), String(localized: "\"Encrypt file in AES-256 vault\""), .privacy, priority: signals.detectedFilenameIntent == "contract" ? 99 : 83)
                add("p1-compress", String(localized: "Compress this PDF to reduce file size"), String(localized: "\"Compress this PDF\""), .conversion, priority: 92)
                add("p1-darkmode", String(localized: "Convert this PDF into eye-friendly Dark Mode"), String(localized: "\"Convert PDF to Dark Mode in Studio\""), .creative, priority: 86)
                add("p1-images", String(localized: "Convert every page of this PDF to PNG images"), String(localized: "\"Convert PDF pages to PNG images\""), .conversion, priority: 82)
                add("p1-lock", String(localized: "Password-protect this PDF or scrub metadata"), String(localized: "\"Lock PDF in Studio\""), .privacy, priority: 80)
                add("p1-briefing-html", String(localized: "Turn this into an interactive executive briefing webpage (.html)"), String(localized: "\"Create interactive executive briefing in Studio\""), .creative, priority: signals.maxPDFPages >= 3 ? 96 : 91)
                add("p1-knowledge-graph", String(localized: "Map key concepts into an interactive knowledge graph (.html)"), String(localized: "\"Create interactive knowledge graph in Studio\""), .intelligence, priority: signals.maxPDFPages >= 3 ? 95 : 89)
                add("p1-twohost-podcast", String(localized: "Turn this document into a two-host AI podcast discussion (.m4a)"), String(localized: "\"Create two-host AI podcast in Studio\""), .workflow, priority: signals.isLongFormDocument ? 99 : 94)
                add("p1-publish-epub", String(localized: "Publish this document as an Apple Books eBook (.epub)"), String(localized: "\"Publish Apple Books eBook in Studio\""), .conversion, priority: (signals.isLongFormDocument || signals.maxPDFPages >= 3) ? 99 : 91)
                add("p1-kanban-board", String(localized: "Turn this into an interactive Kanban action board (.html)"), String(localized: "\"Create Kanban action board in Studio\""), .workflow, priority: signals.hasMeetingTranscriptSignals ? 100 : 88)
                add("p1-audio-briefing", String(localized: "Turn this document into a playable AI audio briefing (.m4a)"), String(localized: "\"Create AI audio briefing in Studio\""), .workflow, priority: signals.isLongFormDocument ? 95 : 89)
                add("p1-share-draft", String(localized: "Draft a ready-to-send email summary for sharing this file"), String(localized: "\"Draft share email from file in Studio\""), .intelligence, priority: 93)
                add("p1-sentiment", String(localized: "Analyze overall tone and sentiment with Apple NaturalLanguage"), String(localized: "\"Analyze document sentiment in Studio\""), .intelligence, priority: 78)
                add("p1-mindmap", String(localized: "Visualize the key concepts as a mind map PNG"), String(localized: "\"Create mind map with Studio\""), .workflow, priority: 76)
                add("p1-inspect", String(localized: "Inspect PDF page count, dimensions, and metadata"), String(localized: "\"Inspect PDF structure in Studio\""), .privacy, priority: 72)
                return selectDiverseSuggestions(from: pool)
            } else {
                add("pn-research-matrix", String(localized: "Cross-check all \(pCount) PDFs into a cited Research Matrix & conflict brief (.html)"), String(localized: "\"Synthesize multi-document research matrix in Studio\""), .intelligence, priority: 100)
                add("pn-merge", String(localized: "Merge all \(pCount) PDFs into a single PDF"), String(localized: "\"Merge these PDFs into one\""), .workflow, priority: 96)
                add("pn-compare", String(localized: "Compare these documents and highlight key differences with AI"), String(localized: "\"Compare documents with Studio AI\""), .intelligence, priority: signals.hasVersionedDocumentPair ? 100 : 97)
                add("pn-compress", String(localized: "Compress all \(pCount) PDFs to smaller file sizes"), String(localized: "\"Compress PDFs in Studio\""), .conversion, priority: 90)
                add("pn-numbers", String(localized: "Add page numbers to all \(pCount) PDFs"), String(localized: "\"Add PDF page numbers in Studio\""), .creative, priority: 82)
                add("pn-privacy", String(localized: "Scrub hidden metadata from all \(pCount) PDFs"), String(localized: "\"Scrub PDF metadata in Studio\""), .privacy, priority: 78)
                return selectDiverseSuggestions(from: pool)
            }
        }

        // 11. Text / Subtitle / CSV / JSON / Markdown document(s)
        if tCount > 0 {
            if hasSubtitleDocs {
                let targetLangName = Self.preferredTranslationTargetDisplayName(forDetectedDocLanguage: signals.detectedDocumentLanguage)
                add("sub-bilingual", String(localized: "Create bilingual dual-language SRT subtitles with Apple Translation"), String(localized: "\"Create bilingual subtitles in Studio\""), .intelligence, priority: 99)
                add("sub-chapters", String(localized: "Generate timestamped chapters and executive summary brief"), String(localized: "\"Generate media chapters with Studio\""), .intelligence, priority: 97)
                add("sub-translate", String(localized: "Translate these subtitles naturally into \(targetLangName)"), String(localized: "\"Translate subtitles with Studio\""), .intelligence, priority: 95)
                add("sub-sync", String(localized: "Shift subtitle timing by +1.0 second to fix sync"), String(localized: "\"Shift subtitle timing in Studio\""), .workflow, priority: 90)
                add("sub-strip", String(localized: "Strip timestamps into a clean text transcript"), String(localized: "\"Strip subtitle timestamps in Studio\""), .conversion, priority: 88)
                add("sub-summary", String(localized: "Summarize the key points of this transcript"), String(localized: "\"Summarize transcript in Studio\""), .creative, priority: 84)
                return selectDiverseSuggestions(from: pool)
            }
            if signals.hasStringCatalogFile {
                if signals.detectedCatalogMissingCount > 0 {
                    add("xc-audit-missing", String(localized: "Audit .xcstrings localization (\(signals.detectedCatalogMissingCount) missing across \(signals.detectedCatalogLanguageCount) languages)"), String(localized: "\"Audit String Catalog in Studio\""), .intelligence, priority: 100)
                } else {
                    add("xc-audit-clean", String(localized: "Inspect \(signals.detectedCatalogKeyCount) keys across \(signals.detectedCatalogLanguageCount) locales in this String Catalog"), String(localized: "\"Audit String Catalog in Studio\""), .intelligence, priority: 100)
                }
                add("xc-export-csv", String(localized: "Export .xcstrings localization coverage audit to CSV"), String(localized: "\"Export String Catalog audit CSV in Studio\""), .conversion, priority: 96)
                return selectDiverseSuggestions(from: pool)
            }
            if signals.hasPlistFile {
                add("plist-json", String(localized: "Convert this Apple .plist property list to formatted JSON"), String(localized: "\"Convert plist to JSON in Studio\""), .conversion, priority: 100)
                if signals.detectedPlistIsBinary {
                    add("plist-xml", String(localized: "Decode this Binary .plist into readable XML & inspect keys"), String(localized: "\"Decode binary plist in Studio\""), .intelligence, priority: 99)
                } else {
                    add("plist-bin", String(localized: "Encode this XML .plist into compact Apple Binary format"), String(localized: "\"Encode binary plist in Studio\""), .workflow, priority: 94)
                }
                return selectDiverseSuggestions(from: pool)
            }
            if signals.hasDiffPatchFile {
                add("diff-summary", String(localized: "Summarize the changes in this diff (+\(signals.detectedDiffAdditions) / -\(signals.detectedDiffDeletions))"), String(localized: "\"Summarize file diff in Studio\""), .intelligence, priority: 100)
                return selectDiverseSuggestions(from: pool)
            }
            if signals.hasMermaidFile {
                add("mmd-render", String(localized: "Open & inspect this interactive Mermaid diagram (\(max(1, signals.detectedMermaidNodeCount)) nodes)"), String(localized: "\"Inspect Mermaid diagram in Studio\""), .creative, priority: 100)
                add("mmd-summary", String(localized: "Explain this architecture flow step by step"), String(localized: "\"Explain Mermaid diagram in Studio\""), .intelligence, priority: 92)
                return selectDiverseSuggestions(from: pool)
            }
            if signals.hasStructuredConfigFile, let cfgExt = signals.detectedConfigExtension {
                let targetA = cfgExt == "toml" ? "YAML" : "TOML"
                add("cfg-to-json", String(localized: "Convert this \(cfgExt.uppercased()) config cleanly to formatted JSON"), String(localized: "\"Convert config to JSON in Studio\""), .conversion, priority: 100)
                add("cfg-to-alt", String(localized: "Transcode this \(cfgExt.uppercased()) config to \(targetA)"), String(localized: "\"Convert structured config in Studio\""), .conversion, priority: 95)
                add("cfg-vault", String(localized: "Encrypt this config in a zero-knowledge AES-256 vault (.myvault)"), String(localized: "\"Encrypt file in AES-256 vault\""), .privacy, priority: 86)
                return selectDiverseSuggestions(from: pool)
            }
            if hasStructuredDocs {
                add("data-xlsx", String(localized: "Convert this dataset into a styled Excel workbook (.xlsx)"), String(localized: "\"Build Excel XLSX workbook in Studio\""), .conversion, priority: signals.hasTabularDataset ? 100 : 96)
                add("data-ipynb", String(localized: "Generate a Python 3 EDA Jupyter notebook (.ipynb) for this dataset"), String(localized: "\"Create Jupyter EDA notebook in Studio\""), .workflow, priority: signals.hasTabularDataset ? 97 : 90)
                add("data-dashboard", String(localized: "Build an interactive Liquid Glass data dashboard webpage (.html)"), String(localized: "\"Create interactive data dashboard in Studio\""), .creative, priority: signals.hasTabularDataset ? 99 : 95)
                add("data-anki", String(localized: "Compile this table into an Anki spaced-repetition deck (.apkg)"), String(localized: "\"Create Anki flashcard deck in Studio\""), .workflow, priority: 93)
                add("data-chart", String(localized: "Analyze this data and visualize top values as a bar chart PNG"), String(localized: "\"Create data chart in Studio\""), .creative, priority: 96)
                add("data-convert", String(localized: "Convert cleanly between CSV and formatted JSON"), String(localized: "\"Convert CSV or JSON in Studio\""), .conversion, priority: 92)
                add("data-summary", String(localized: "Analyze and summarize key insights from this data"), String(localized: "\"Analyze data file in Studio\""), .intelligence, priority: 94)
                add("data-redact", String(localized: "Redact emails, phone numbers, and personal info safely"), String(localized: "\"Redact sensitive info in Studio\""), .privacy, priority: 86)
                add("data-pie", String(localized: "Render a donut/pie chart PNG of the top categories"), String(localized: "\"Create pie chart in Studio\""), .workflow, priority: 80)
                return selectDiverseSuggestions(from: pool)
            }
            if tCount >= 2 {
                add("txtn-diff-patch", String(localized: "Generate a POSIX unified diff patch (.diff) comparing these files"), String(localized: "\"Generate unified diff patch in Studio\""), .workflow, priority: (signals.hasVersionedDocumentPair || signals.isSourceCodeDocument) ? 100 : 96)
                add("txtn-research-matrix", String(localized: "Cross-check all \(tCount) documents into a cited Research Matrix & conflict brief (.html)"), String(localized: "\"Synthesize multi-document research matrix in Studio\""), .intelligence, priority: 100)
                add("txtn-compare", String(localized: "Compare these documents and highlight key differences with AI"), String(localized: "\"Compare documents with Studio AI\""), .intelligence, priority: 97)
                add("txtn-merge", String(localized: "Merge all \(tCount) documents into one Markdown file"), String(localized: "\"Merge text files in Studio\""), .workflow, priority: 92)
                add("txtn-summary", String(localized: "Summarize all documents into a PDF report"), String(localized: "\"Summarize documents in Studio\""), .conversion, priority: 88)
                add("txtn-redact", String(localized: "Redact emails, phone numbers, and personal info safely"), String(localized: "\"Redact sensitive info in Studio\""), .privacy, priority: 84)
                add("txtn-zip", String(localized: "Bundle all \(tCount) documents into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .privacy, priority: 76)
                return selectDiverseSuggestions(from: pool)
            }
            let targetDocLang = Self.preferredTranslationTargetDisplayName(forDetectedDocLanguage: signals.detectedDocumentLanguage)
            if signals.isSourceCodeDocument {
                add("txt-code-arch", String(localized: "Map this code into an interactive architecture blueprint (.html)"), String(localized: "\"Create code architecture blueprint in Studio\""), .creative, priority: 100)
            }
            if signals.hasDatesOrScheduleInDocument {
                add("txt-date-ics", String(localized: "Extract event details into an Apple Calendar (.ics) invite"), String(localized: "\"Extract calendar event with Studio\""), .workflow, priority: 98)
            }
            if signals.hasMeetingTranscriptSignals {
                add("txt-kanban-board", String(localized: "Turn this into an interactive Kanban action board (.html)"), String(localized: "\"Create Kanban action board in Studio\""), .workflow, priority: 100)
            } else {
                add("txt-kanban-board", String(localized: "Turn this into an interactive Kanban action board (.html)"), String(localized: "\"Create Kanban action board in Studio\""), .workflow, priority: 89)
            }
            add("txt-publish-epub", String(localized: "Publish this document as an Apple Books eBook (.epub)"), String(localized: "\"Publish Apple Books eBook in Studio\""), .conversion, priority: signals.isLongFormDocument ? 99 : 90)
            add("txt-anki-deck", String(localized: "Turn these notes into an Anki spaced-repetition deck (.apkg)"), String(localized: "\"Create Anki flashcard deck in Studio\""), .workflow, priority: signals.isLongFormDocument ? 97 : 92)
            add("txt-pdf", String(localized: "Summarize key points and save as a PDF report"), String(localized: "\"Summarize this file in Studio\""), .intelligence, priority: 95)
            add("txt-share-draft", String(localized: "Draft a ready-to-send email summary for sharing this file"), String(localized: "\"Draft share email from file in Studio\""), .intelligence, priority: 92)
            add("txt-knowledge-graph", String(localized: "Map key concepts into an interactive knowledge graph (.html)"), String(localized: "\"Create interactive knowledge graph in Studio\""), .creative, priority: signals.isLongFormDocument ? 95 : 88)
            add("txt-twohost-podcast", String(localized: "Turn this document into a two-host AI podcast discussion (.m4a)"), String(localized: "\"Create two-host AI podcast in Studio\""), .workflow, priority: signals.isLongFormDocument ? 98 : 93)
            add("txt-audio-briefing", String(localized: "Turn this document into a playable AI audio briefing (.m4a)"), String(localized: "\"Create AI audio briefing in Studio\""), .workflow, priority: signals.isLongFormDocument ? 94 : 88)
            add("txt-audit", String(localized: "Audit this document for key risks, deadlines, and action items"), String(localized: "\"Audit document risks with Studio\""), .intelligence, priority: signals.detectedFilenameIntent == "contract" ? 99 : 87)
            add("txt-tags", String(localized: "Extract semantic topics and search tags with Apple Intelligence"), String(localized: "\"Extract topics and tags in Studio\""), .intelligence, priority: 90)
            add("txt-metrics", String(localized: "Analyze word count, reading time, entities, and keywords"), String(localized: "\"Analyze document metrics in Studio\""), .intelligence, priority: 89)
            add("txt-translate", String(localized: "Translate this document naturally into \(targetDocLang)"), String(localized: "\"Translate this file in Studio\""), .conversion, priority: signals.hasForeignLanguageDocument ? 99 : 91)
            add("txt-mindmap", String(localized: "Visualize the key concepts as a mind map PNG"), String(localized: "\"Create mind map with Studio\""), .creative, priority: 88)
            add("txt-slides", String(localized: "Turn this document into a 5-slide presentation deck"), String(localized: "\"Create slide deck with Studio\""), .workflow, priority: 84)
            add("txt-redact", String(localized: "Redact emails, phone numbers, and personal info safely"), String(localized: "\"Redact sensitive info in Studio\""), .privacy, priority: signals.hasSensitivePIIInDocument ? 98 : 85)
            add("txt-voiceover", String(localized: "Synthesize spoken voiceover audio (.m4a) from this text"), String(localized: "\"Generate voiceover audio in Studio\""), .privacy, priority: 74)
            return selectDiverseSuggestions(from: pool)
        }

        // 12. ZIP archive(s)
        if zCount > 0 {
            add("zip-extract", String(localized: "Extract all files from this ZIP archive"), String(localized: "\"Extract this ZIP archive in Studio\""), .conversion, priority: 98)
            add("zip-inspect", String(localized: "List all files and sizes inside this ZIP archive"), String(localized: "\"Inspect ZIP contents in Studio\""), .intelligence, priority: 92)
            add("zip-checksum", String(localized: "Compute SHA-256 checksum for this archive"), String(localized: "\"Verify file checksum in Studio\""), .privacy, priority: 84)
            return selectDiverseSuggestions(from: pool)
        }

        // 12b. Standard MIDI score (.mid / .midi)
        if signals.hasMIDIFile {
            add("midi-render-piano", String(localized: "Render this MIDI score into warm studio piano audio (.m4a)"), String(localized: "\"Render MIDI score to audio in Studio\""), .conversion, priority: 100)
            add("midi-musicxml", String(localized: "Engrave this MIDI score into MusicXML sheet music (.musicxml)"), String(localized: "\"Convert MIDI to MusicXML in Studio\""), .creative, priority: 99)
            add("midi-render-electric", String(localized: "Render this MIDI score with warm electric Rhodes piano (.m4a)"), String(localized: "\"Render MIDI electric piano in Studio\""), .creative, priority: 95)
            add("midi-zip", String(localized: "Bundle attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .workflow, priority: 74)
            return selectDiverseSuggestions(from: pool)
        }

        // 12c. CoreText Font file (.ttf / .otf / .ttc)
        if signals.hasFontFile {
            if let family = signals.detectedFontFamilyName, !family.isEmpty {
                add("font-specimen-named", String(localized: "Build an interactive CoreText Type Specimen & CSS kit for \(family) (.html)"), String(localized: "\"Create font type specimen in Studio\""), .creative, priority: 100)
            } else {
                add("font-specimen", String(localized: "Build an interactive CoreText Type Specimen & CSS/SwiftUI kit (.html)"), String(localized: "\"Create font type specimen in Studio\""), .creative, priority: 100)
            }
            add("font-zip", String(localized: "Bundle attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .workflow, priority: 74)
            return selectDiverseSuggestions(from: pool)
        }

        // 12d. SQLite database (.sqlite / .sqlite3 / .db)
        if signals.hasSQLiteFile {
            if let primaryTable = signals.detectedSQLitePrimaryTable, signals.detectedSQLiteTableCount > 0 {
                add("db-explore-named", String(localized: "Explore '\(primaryTable)' & \(signals.detectedSQLiteTableCount) SQLite tables as an interactive dashboard (.html)"), String(localized: "\"Explore SQLite database in Studio\""), .intelligence, priority: 100)
                add("db-export-csv", String(localized: "Export table '\(primaryTable)' from this SQLite database to CSV"), String(localized: "\"Export SQLite table to CSV in Studio\""), .conversion, priority: 96)
            } else {
                add("db-explore", String(localized: "Inspect this SQLite database schema & rows as an interactive HTML explorer"), String(localized: "\"Explore SQLite database in Studio\""), .intelligence, priority: 100)
                add("db-export-csv", String(localized: "Export the main SQLite table to a clean CSV spreadsheet"), String(localized: "\"Export SQLite table to CSV in Studio\""), .conversion, priority: 95)
            }
            add("db-export-json", String(localized: "Export all SQLite tables into structured JSON"), String(localized: "\"Export SQLite database to JSON in Studio\""), .workflow, priority: 90)
            add("db-export-xlsx", String(localized: "Export every SQLite table as a multi-sheet Excel workbook (.xlsx)"), String(localized: "\"Export SQLite to Excel XLSX in Studio\""), .conversion, priority: 98)
            return selectDiverseSuggestions(from: pool)
        }

        // 12e. Synced LRC lyrics (.lrc)
        if signals.hasLRCFile {
            add("lrc-video", String(localized: "Render a Liquid Glass kinetic lyric video from these \(max(1, signals.detectedLRCLineCount)) lines (.mp4)"), String(localized: "\"Create synced lyric video in Studio\""), .creative, priority: 100)
            add("lrc-translate", String(localized: "Translate these lyrics on-device with Apple Translation"), String(localized: "\"Translate lyrics in Studio\""), .intelligence, priority: 92)
            return selectDiverseSuggestions(from: pool)
        }

        // 12f. CoreHaptics (.ahap) & Adobe Swatch Palette (.ase / .gpl)
        if signals.hasAHAPFile {
            add("ahap-inspect", String(localized: "Inspect file details and compute SHA-256 checksum for this .ahap pattern"), String(localized: "\"Verify file checksum in Studio\""), .intelligence, priority: 96)
            add("ahap-zip", String(localized: "Bundle attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .workflow, priority: 84)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasColorPaletteFile {
            add("ase-inspect", String(localized: "Inspect file details and compute SHA-256 checksum for this palette"), String(localized: "\"Verify file checksum in Studio\""), .intelligence, priority: 95)
            add("ase-zip", String(localized: "Bundle attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .workflow, priority: 84)
            return selectDiverseSuggestions(from: pool)
        }

        // 12g. Apple Wallet Pass (.pkpass), MusicXML (.musicxml/.mxl), Anki Deck (.apkg)
        if signals.hasWalletPassFile {
            if let org = signals.detectedWalletPassOrg, !org.isEmpty {
                add("pkpass-inspect-named", String(localized: "Inspect '\(org)' Apple Wallet pass, fields & barcode (.pkpass)"), String(localized: "\"Inspect Apple Wallet pass in Studio\""), .intelligence, priority: 100)
            } else {
                add("pkpass-inspect", String(localized: "Inspect this Apple Wallet pass, fields & barcode (.pkpass)"), String(localized: "\"Inspect Apple Wallet pass in Studio\""), .intelligence, priority: 100)
            }
            add("pkpass-checksum", String(localized: "Compute SHA-256 checksum for this file"), String(localized: "\"Verify file checksum in Studio\""), .privacy, priority: 84)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasMusicXMLFile {
            add("mxml-transpose-up", String(localized: "Transpose this MusicXML sheet score up +2 semitones (.musicxml)"), String(localized: "\"Transpose MusicXML score in Studio\""), .creative, priority: 100)
            add("mxml-transpose-down", String(localized: "Transpose this MusicXML sheet score down -2 semitones (.musicxml)"), String(localized: "\"Transpose MusicXML score in Studio\""), .conversion, priority: 95)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasAnkiDeckFile {
            if let deckName = signals.detectedAnkiDeckName, signals.detectedAnkiCardCount > 0 {
                add("apkg-study-named", String(localized: "Open & study '\(deckName)' (\(signals.detectedAnkiCardCount) Anki flashcards)"), String(localized: "\"Inspect Anki deck in Studio\""), .intelligence, priority: 100)
            } else {
                add("apkg-study", String(localized: "Open & study this Anki flashcard deck (.apkg)"), String(localized: "\"Inspect Anki deck in Studio\""), .intelligence, priority: 100)
            }
            add("apkg-checksum", String(localized: "Compute SHA-256 checksum for this file"), String(localized: "\"Verify file checksum in Studio\""), .privacy, priority: 82)
            return selectDiverseSuggestions(from: pool)
        }

        // 12h. Nebula formats: Office (.xlsx/.docx), AES-256 Vault (.myvault), X.509 Cert, Jupyter (.ipynb), Email (.eml), Comic (.cbz)
        if signals.hasExcelXLSXFile {
            let t = signals.detectedXLSXTitle ?? "workbook"
            add("xlsx-inspect", String(localized: "Inspect '\(t)' spreadsheet (\(max(1, signals.detectedXLSXSheetCount)) sheets, \(signals.detectedXLSXRowCount) rows)"), String(localized: "\"Inspect Excel workbook in Studio\""), .intelligence, priority: 100)
            add("xlsx-csv", String(localized: "Export the primary Excel sheet cleanly to CSV"), String(localized: "\"Convert Excel XLSX to CSV in Studio\""), .conversion, priority: 96)
            add("xlsx-json", String(localized: "Convert all Excel sheets into structured JSON"), String(localized: "\"Convert Excel XLSX to JSON in Studio\""), .workflow, priority: 91)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasWordDOCXFile {
            let t = signals.detectedDOCXTitle ?? "document"
            add("docx-inspect", String(localized: "Open & inspect '\(t)' Word document (\(signals.detectedDOCXWordCount) words)"), String(localized: "\"Inspect Word DOCX in Studio\""), .intelligence, priority: 100)
            add("docx-pdf", String(localized: "Render this Word document (.docx) into an archival PDF"), String(localized: "\"Convert Word DOCX to PDF in Studio\""), .conversion, priority: 97)
            add("docx-md", String(localized: "Convert this Word document (.docx) to clean Markdown"), String(localized: "\"Convert Word DOCX to Markdown in Studio\""), .workflow, priority: 92)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasEncryptedVaultFile {
            let orig = signals.detectedVaultOriginalName ?? "file"
            add("vault-unlock", String(localized: "Decrypt & unlock AES-256 vault '\(orig)' (.myvault)"), String(localized: "\"Unlock encrypted Studio vault\""), .privacy, priority: 100)
            add("vault-checksum", String(localized: "Compute SHA-256 checksum for this vault container"), String(localized: "\"Verify file checksum in Studio\""), .intelligence, priority: 86)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasCertificateFile {
            let cn = signals.detectedCertCommonName ?? "certificate"
            if let days = signals.detectedCertDaysRemaining {
                if days < 0 {
                    add("cert-audit-exp", String(localized: "Audit expired SSL/TLS certificate '\(cn)' (expired \(-days) days ago)"), String(localized: "\"Audit X.509 certificate in Studio\""), .privacy, priority: 100)
                } else {
                    add("cert-audit-days", String(localized: "Audit SSL/TLS certificate '\(cn)' (\(days) days remaining)"), String(localized: "\"Audit X.509 certificate in Studio\""), .privacy, priority: 100)
                }
            } else {
                add("cert-audit", String(localized: "Audit X.509 certificate '\(cn)', SANs & SHA-256 fingerprint"), String(localized: "\"Audit X.509 certificate in Studio\""), .privacy, priority: 100)
            }
            add("cert-der", String(localized: "Convert this X.509 certificate to binary DER format (.der)"), String(localized: "\"Convert certificate to DER in Studio\""), .conversion, priority: 92)
            add("cert-pem", String(localized: "Convert this X.509 certificate to Base64 PEM format (.pem)"), String(localized: "\"Convert certificate to PEM in Studio\""), .workflow, priority: 90)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasJupyterNotebookFile {
            let t = signals.detectedNotebookTitle ?? "notebook"
            let k = signals.detectedNotebookKernel ?? "Python 3"
            add("ipynb-inspect", String(localized: "Inspect '\(t)' notebook (\(signals.detectedNotebookCellCount) cells, \(k))"), String(localized: "\"Inspect Jupyter notebook in Studio\""), .intelligence, priority: 100)
            add("ipynb-py", String(localized: "Extract code cells from this Jupyter notebook into a clean .py script"), String(localized: "\"Export Jupyter notebook to Python script\""), .conversion, priority: 96)
            add("ipynb-pdf", String(localized: "Publish this Jupyter notebook (.ipynb) as a clean PDF report"), String(localized: "\"Export Jupyter notebook to PDF\""), .workflow, priority: 92)
            add("ipynb-md", String(localized: "Export this Jupyter notebook (.ipynb) to Markdown (.md)"), String(localized: "\"Export Jupyter notebook to Markdown\""), .creative, priority: 88)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasEmailEMLFile {
            let subj = signals.detectedEmailSubject ?? "email"
            add("eml-inspect", String(localized: "Inspect & verify SPF/DKIM for email '\(subj)'"), String(localized: "\"Inspect email EML in Studio\""), .intelligence, priority: 100)
            add("eml-reply", String(localized: "Summarize this email & draft a ready-to-send reply with AI"), String(localized: "\"Summarize and reply to email in Studio\""), .workflow, priority: 98)
            if signals.detectedEmailAttachmentCount > 0 {
                add("eml-extract", String(localized: "Extract all \(signals.detectedEmailAttachmentCount) attachment(s) from this email (.eml)"), String(localized: "\"Extract email attachments in Studio\""), .conversion, priority: 99)
            }
            add("eml-pdf", String(localized: "Archive this email (.eml) as a printable A4 PDF"), String(localized: "\"Archive email as PDF in Studio\""), .privacy, priority: 91)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasComicCBZFile {
            let t = signals.detectedComicTitle ?? "comic"
            add("cbz-read", String(localized: "Open & read '\(t)' (\(signals.detectedComicPageCount) pages, \(signals.detectedComicIsManga ? "RTL Manga" : "Comic"))"), String(localized: "\"Open CBZ comic book in Studio\""), .creative, priority: 100)
            add("cbz-checksum", String(localized: "Compute SHA-256 checksum for this file"), String(localized: "\"Verify file checksum in Studio\""), .privacy, priority: 82)
            return selectDiverseSuggestions(from: pool)
        }

        // 12i. Celestia formats: PowerPoint (.pptx), ChordPro (.cho), OPML (.opml), BibTeX/RIS (.bib/.ris), HAR (.har), ICC (.icc), LaTeX (.tex), RSS/Atom (.rss/.atom)
        if signals.hasPresentationPPTXFile {
            let t = signals.detectedPPTXTitle ?? "deck"
            add("pptx-inspect", String(localized: "Open & inspect '\(t)' slides (\(max(1, signals.detectedPPTXSlideCount)) slides)"), String(localized: "\"Inspect PowerPoint deck in Studio\""), .intelligence, priority: 100)
            add("pptx-pdf", String(localized: "Export this PowerPoint presentation (.pptx) to widescreen PDF"), String(localized: "\"Convert PPTX to PDF in Studio\""), .conversion, priority: 97)
            add("pptx-md", String(localized: "Extract all slides & speaker notes to Markdown (.md)"), String(localized: "\"Extract PPTX speaker notes in Studio\""), .workflow, priority: 93)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasChordProFile {
            let t = signals.detectedChordProTitle ?? "song"
            let k = signals.detectedChordProKey ?? "C"
            add("cho-play", String(localized: "Open & strum '\(t)' ChordPro lead sheet (key of \(k))"), String(localized: "\"Open ChordPro lead sheet in Studio\""), .creative, priority: 100)
            add("cho-pdf", String(localized: "Render this ChordPro lead sheet into a printable PDF songbook with fretboard diagrams"), String(localized: "\"Export ChordPro PDF songbook in Studio\""), .conversion, priority: 96)
            add("cho-transpose", String(localized: "Transpose this ChordPro sheet up +2 semitones (.cho)"), String(localized: "\"Transpose ChordPro chords in Studio\""), .workflow, priority: 91)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasOPMLFile {
            let t = signals.detectedOPMLTitle ?? "outline"
            add("opml-map", String(localized: "Visualize '\(t)' as an interactive radial mind map (\(signals.detectedOPMLNodeCount) nodes)"), String(localized: "\"Inspect OPML mind map in Studio\""), .creative, priority: 100)
            add("opml-pptx", String(localized: "Convert this OPML mind map into a 16:9 PowerPoint presentation (.pptx)"), String(localized: "\"Convert OPML to PPTX in Studio\""), .conversion, priority: 95)
            add("opml-md", String(localized: "Convert this OPML mind map into hierarchical Markdown (.md)"), String(localized: "\"Convert OPML to Markdown in Studio\""), .workflow, priority: 91)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasBibliographyFile {
            let fmt = signals.detectedBibFormat ?? "BibTeX"
            add("bib-view", String(localized: "Format \(max(1, signals.detectedBibEntryCount)) \(fmt) references in APA, MLA, IEEE & Chicago"), String(localized: "\"Format bibliography citations in Studio\""), .intelligence, priority: 100)
            add("bib-md", String(localized: "Convert this BibTeX library to APA Markdown references"), String(localized: "\"Export APA bibliography in Studio\""), .conversion, priority: 95)
            add("bib-csv", String(localized: "Export these bibliographic references to a CSV literature table"), String(localized: "\"Convert bibliography to CSV in Studio\""), .workflow, priority: 90)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasHARTraceFile {
            if signals.detectedHARSensitiveCount > 0 {
                add("har-sanitize", String(localized: "Sanitize HAR trace offline — redact \(signals.detectedHARSensitiveCount) sensitive auth headers & tokens"), String(localized: "\"Sanitize HAR network trace in Studio\""), .privacy, priority: 100)
            } else {
                add("har-sanitize", String(localized: "Sanitize this HAR trace offline by redacting cookies, auth headers, and API tokens"), String(localized: "\"Sanitize HAR network trace in Studio\""), .privacy, priority: 96)
            }
            add("har-inspect", String(localized: "Inspect HAR waterfall timeline (\(signals.detectedHARRequestCount) requests, \(signals.detectedHARErrorCount) errors)"), String(localized: "\"Inspect HAR trace in Studio\""), .intelligence, priority: 99)
            add("har-curl", String(localized: "Export safe cURL replay commands (.sh) from this HAR trace"), String(localized: "\"Export HAR to cURL in Studio\""), .workflow, priority: 91)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasICCProfileFile {
            let name = signals.detectedICCProfileName ?? "profile"
            add("icc-inspect", String(localized: "Plot CIE 1931 gamut triangle & TRC curves for '\(name)'"), String(localized: "\"Inspect ICC color profile in Studio\""), .intelligence, priority: 100)
            add("icc-checksum", String(localized: "Compute SHA-256 checksum for this file"), String(localized: "\"Verify file checksum in Studio\""), .privacy, priority: 84)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasLaTeXFile {
            let t = signals.detectedLaTeXTitle ?? "paper"
            add("tex-view", String(localized: "Preview typeset LaTeX paper '\(t)' (\(signals.detectedLaTeXEquationCount) equations)"), String(localized: "\"Preview LaTeX document in Studio\""), .intelligence, priority: 100)
            add("tex-pdf", String(localized: "Typeset this LaTeX document (.tex) into a clean offline PDF"), String(localized: "\"Convert LaTeX to PDF in Studio\""), .conversion, priority: 97)
            add("tex-md", String(localized: "Convert this LaTeX document (.tex) to Markdown with math blocks"), String(localized: "\"Convert LaTeX to Markdown in Studio\""), .workflow, priority: 91)
            return selectDiverseSuggestions(from: pool)
        }
        if signals.hasRSSFeedFile {
            let t = signals.detectedRSSFeedTitle ?? "feed"
            add("rss-read", String(localized: "Inspect '\(t)' feed (\(signals.detectedRSSItemCount) items)"), String(localized: "\"Inspect RSS feed in Studio\""), .intelligence, priority: 100)
            add("rss-md", String(localized: "Convert this RSS / Atom feed into a clean Markdown reader digest"), String(localized: "\"Convert RSS feed to Markdown in Studio\""), .conversion, priority: 95)
            add("rss-json", String(localized: "Convert this RSS / Atom feed to JSON Feed 1.1 (.json)"), String(localized: "\"Convert RSS to JSON Feed in Studio\""), .workflow, priority: 90)
            return selectDiverseSuggestions(from: pool)
        }

        // 13. Fallback for other file types
        add("other-inspect", String(localized: "Inspect file details, codecs, and metadata"), String(localized: "\"Inspect media batch summary with MyConverter\""), .intelligence, priority: 90)
        add("other-zip", String(localized: "Bundle attached files into a ZIP archive"), String(localized: "\"Create ZIP archive in Studio\""), .workflow, priority: 85)
        add("other-smart", String(localized: "Convert to the most compatible format"), String(localized: "\"Smart convert media with MyConverter\""), .conversion, priority: 88)
        return selectDiverseSuggestions(from: pool)
    }

    // MARK: - Natural-Language Task Execution

    func runSuggestion(_ item: StudioSuggestionItem) {
        promptText = item.prompt
        if canRun {
            runPrompt()
        }
    }

    // MARK: - Live Typing-Aware Suggestion Matcher (Bilingual + Chosung + Lemmatization + Fuzzy + Dynamic Parameters)

    private enum StudioCatalogMediaRequirement {
        case anyFile
        case multipleFiles
        case video
        case multipleVideos
        case image
        case multipleImages
        case audio
        case audioOrVideo
        case multipleAudio
        case pdf
        case multiplePDFs
        case text
        case multipleText
        case zip
        case videoAndAudio
        case videoAndImage
        case pdfAndImage
        case imageAndAudio
        case imageOrPDF
        case audioVideoOrText
        case midiFile
        case fontFile
        case sqliteFile
        case cameraRAWFile
        case walletPassFile
        case musicXMLFile
        case ankiDeckFile
        case plistOrCatalogFile
        case diffPatchFile
        case excelOrTabular
        case wordOrDocument
        case vaultFile
        case anyAttachedFile
        case certificateFile
        case notebookOrTabular
        case emailFile
        case comicOrVisualPages
        case mermaidOrAny
        case configFile
        case presentationOrAny
        case chordProOrMedia
        case bibliographyOrDoc
        case harTraceFile
        case iccOrImage
        case rssOrMedia
        case audioOrMIDI
        case videoOrBurstImages
        case imageOrVideo
        case fileFreeOrAny
    }

    private struct StudioSearchableSuggestion {
        let id: String
        let prompt: String
        let siriHint: String
        let keywords: [String]
        let requirement: StudioCatalogMediaRequirement
        let category: StudioSuggestionCategory
    }

    private func satisfies(_ requirement: StudioCatalogMediaRequirement) -> Bool {
        let hasOutVideo = latestResult?.outputFiles.contains { ["mp4", "mov", "m4v", "mkv", "webm"].contains($0.fileExtension.lowercased()) } ?? false
        let hasOutImage = latestResult?.outputFiles.contains { ["png", "jpg", "jpeg", "webp", "heic", "tiff", "avif"].contains($0.fileExtension.lowercased()) } ?? false
        let hasOutAudio = latestResult?.outputFiles.contains { ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus"].contains($0.fileExtension.lowercased()) } ?? false
        let hasOutPDF = latestResult?.outputFiles.contains { $0.fileExtension.lowercased() == "pdf" } ?? false
        let hasOutText = !(latestResult?.textOutput ?? "").isEmpty

        switch requirement {
        case .anyFile:
            return !attachedURLs.isEmpty || !(latestResult?.outputFiles.isEmpty ?? true)
        case .multipleFiles:
            return attachedURLs.count >= 2 || (latestResult?.outputFiles.count ?? 0) >= 2
        case .video:
            return hasVideos || hasOutVideo
        case .multipleVideos:
            return videoCount >= 2
        case .image:
            return hasImages || hasOutImage
        case .multipleImages:
            return imageCount >= 2
        case .audio:
            return hasAudio || hasOutAudio
        case .audioOrVideo:
            return hasAudio || hasVideos || hasOutAudio || hasOutVideo
        case .multipleAudio:
            return audioCount >= 2
        case .pdf:
            return hasPDFs || hasOutPDF
        case .multiplePDFs:
            return pdfCount >= 2
        case .text:
            return hasTextDocuments || hasOutText
        case .multipleText:
            return textDocumentCount >= 2
        case .zip:
            return hasZIPs
        case .videoAndAudio:
            return hasVideos && hasAudio
        case .videoAndImage:
            return hasVideos && hasImages
        case .pdfAndImage:
            return hasPDFs && hasImages
        case .imageAndAudio:
            return hasImages && hasAudio
        case .imageOrPDF:
            return hasImages || hasPDFs || hasOutImage || hasOutPDF
        case .audioVideoOrText:
            return hasAudio || hasVideos || hasTextDocuments || hasOutAudio || hasOutVideo || hasOutText
        case .midiFile:
            let hasOutMIDI = latestResult?.outputFiles.contains { ["mid", "midi"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasMIDIFile || hasOutMIDI
        case .fontFile:
            let hasOutFont = latestResult?.outputFiles.contains { ["ttf", "otf", "ttc"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasFontFile || hasOutFont
        case .sqliteFile:
            let hasOutDB = latestResult?.outputFiles.contains { ["sqlite", "sqlite3", "db"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasSQLiteFile || hasOutDB
        case .cameraRAWFile:
            return attachedFileSignals.hasCameraRAWFile
        case .walletPassFile:
            let hasOutPK = latestResult?.outputFiles.contains { $0.fileExtension.lowercased() == "pkpass" } ?? false
            return attachedFileSignals.hasWalletPassFile || hasOutPK
        case .musicXMLFile:
            let hasOutMXML = latestResult?.outputFiles.contains { ["musicxml", "mxl"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasMusicXMLFile || hasOutMXML
        case .ankiDeckFile:
            let hasOutAPKG = latestResult?.outputFiles.contains { $0.fileExtension.lowercased() == "apkg" } ?? false
            return attachedFileSignals.hasAnkiDeckFile || hasOutAPKG
        case .plistOrCatalogFile:
            let hasOutPlist = latestResult?.outputFiles.contains { ["plist", "xcstrings"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasPlistFile || attachedFileSignals.hasStringCatalogFile || hasOutPlist
        case .diffPatchFile:
            let hasOutDiff = latestResult?.outputFiles.contains { ["diff", "patch"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasDiffPatchFile || hasOutDiff
        case .excelOrTabular:
            let hasOutXLSX = latestResult?.outputFiles.contains { ["xlsx", "csv", "tsv", "json", "sqlite", "db"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasExcelXLSXFile || attachedFileSignals.hasTabularDataset || attachedFileSignals.hasSQLiteFile || hasTextDocuments || hasImages || hasOutXLSX || attachedURLs.isEmpty
        case .wordOrDocument:
            let hasOutDOCX = latestResult?.outputFiles.contains { ["docx", "pdf", "md", "txt"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasWordDOCXFile || hasPDFs || hasTextDocuments || hasImages || hasOutDOCX || attachedURLs.isEmpty
        case .vaultFile:
            let hasOutVault = latestResult?.outputFiles.contains { $0.fileExtension.lowercased() == "myvault" } ?? false
            return attachedFileSignals.hasEncryptedVaultFile || hasOutVault
        case .anyAttachedFile:
            return !attachedURLs.isEmpty || !(latestResult?.outputFiles.isEmpty ?? true)
        case .certificateFile:
            let hasOutCert = latestResult?.outputFiles.contains { ["pem", "cer", "crt", "der"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasCertificateFile || hasOutCert
        case .notebookOrTabular:
            let hasOutNB = latestResult?.outputFiles.contains { ["ipynb", "csv", "tsv"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasJupyterNotebookFile || attachedFileSignals.hasTabularDataset || hasOutNB
        case .emailFile:
            let hasOutEML = latestResult?.outputFiles.contains { $0.fileExtension.lowercased() == "eml" } ?? false
            return attachedFileSignals.hasEmailEMLFile || hasOutEML
        case .comicOrVisualPages:
            let hasOutCBZ = latestResult?.outputFiles.contains { $0.fileExtension.lowercased() == "cbz" } ?? false
            return attachedFileSignals.hasComicCBZFile || hasImages || hasPDFs || hasOutCBZ
        case .mermaidOrAny:
            return true
        case .configFile:
            let hasOutCfg = latestResult?.outputFiles.contains { ["yaml", "yml", "toml", "json"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasStructuredConfigFile || attachedFileSignals.attachedExtensions.contains("json") || hasOutCfg
        case .presentationOrAny:
            return true
        case .chordProOrMedia:
            let hasOutCho = latestResult?.outputFiles.contains { ["cho", "chordpro"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasChordProFile || hasAudio || hasVideos || hasTextDocuments || hasOutCho || attachedURLs.isEmpty
        case .bibliographyOrDoc:
            let hasOutBib = latestResult?.outputFiles.contains { ["bib", "ris"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasBibliographyFile || hasPDFs || hasTextDocuments || hasImages || hasOutBib
        case .harTraceFile:
            let hasOutHAR = latestResult?.outputFiles.contains { $0.fileExtension.lowercased() == "har" } ?? false
            return attachedFileSignals.hasHARTraceFile || hasOutHAR
        case .iccOrImage:
            let hasOutICC = latestResult?.outputFiles.contains { ["icc", "icm"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasICCProfileFile || hasImages || hasOutImage || hasOutICC || attachedURLs.isEmpty
        case .rssOrMedia:
            let hasOutRSS = latestResult?.outputFiles.contains { ["rss", "atom"].contains($0.fileExtension.lowercased()) } ?? false
            return attachedFileSignals.hasRSSFeedFile || hasAudio || hasVideos || hasTextDocuments || hasOutRSS || attachedURLs.isEmpty
        case .audioOrMIDI:
            let hasOutMIDI = latestResult?.outputFiles.contains { ["mid", "midi", "musicxml", "mxl"].contains($0.fileExtension.lowercased()) } ?? false
            return hasAudio || hasOutAudio || attachedFileSignals.hasMIDIFile || attachedFileSignals.hasMusicXMLFile || hasOutMIDI
        case .videoOrBurstImages:
            return hasVideos || hasOutVideo || imageCount >= 2
        case .imageOrVideo:
            return hasImages || hasVideos || hasOutImage || hasOutVideo
        case .fileFreeOrAny:
            return true
        }
    }

    /// Extracts Korean Hangul initial consonants (초성) so queries like "ㅂㄱ" or "ㅈㅁ" match "배경" or "자막".
    private static func hangulChosung(of text: String) -> String {
        let chosungList: [Character] = [
            "ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ", "ㅃ",
            "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"
        ]
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v >= 0xAC00 && v <= 0xD7A3 {
                let idx = Int((v - 0xAC00) / 588)
                result.append(chosungList[idx])
            } else {
                result.append(Character(scalar))
            }
        }
        return result
    }

    private static func isPureHangulChosung(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        return token.unicodeScalars.allSatisfy { $0.value >= 0x3131 && $0.value <= 0x314E }
    }

    /// Korean IME mid-syllable prefix matcher: matches partially composed Hangul tokens like
    /// "배ㄱ" -> "배경", "압ㅊ" -> "압축", "자ㅁ" -> "자막", or "바" -> "발표" / "박수".
    private static func matchesHangulPrefix(_ query: String, target: String) -> Bool {
        let qScalars = Array(query.unicodeScalars)
        let tScalars = Array(target.unicodeScalars)
        guard !qScalars.isEmpty, qScalars.count <= tScalars.count else { return false }

        // All preceding scalars before the final character must match strictly
        if qScalars.count > 1 {
            for idx in 0..<(qScalars.count - 1) {
                if qScalars[idx] != tScalars[idx] { return false }
            }
        }

        let qLast = qScalars[qScalars.count - 1].value
        let tCur = tScalars[qScalars.count - 1].value
        if qLast == tCur { return true }

        guard tCur >= 0xAC00 && tCur <= 0xD7A3 else { return false }
        let tBase = Int(tCur - 0xAC00)
        let tCho = tBase / 588
        let tJung = (tBase % 588) / 28

        let chosungScalars: [UInt32] = [
            0x3131, 0x3132, 0x3134, 0x3137, 0x3138, 0x3139, 0x3141, 0x3142, 0x3143,
            0x3145, 0x3146, 0x3147, 0x3148, 0x3149, 0x314A, 0x314B, 0x314C, 0x314D, 0x314E
        ]

        // Case 1: Final query char is a standalone Hangul compatibility jamo (e.g. "배ㄱ" -> "배경")
        if qLast >= 0x3131 && qLast <= 0x314E {
            return chosungScalars[tCho] == qLast
        }

        // Case 2: Final query char is an open Hangul syllable (no jongseong) matching same cho+jung (e.g. "바" -> "발표")
        if qLast >= 0xAC00 && qLast <= 0xD7A3 {
            let qBase = Int(qLast - 0xAC00)
            let qCho = qBase / 588
            let qJung = (qBase % 588) / 28
            let qJong = qBase % 28
            if qJong == 0 && qCho == tCho && qJung == tJung {
                return true
            }
        }
        return false
    }

    /// Fast edit-distance <= 1 OR adjacent-character transposition check for English typo tolerance
    /// (e.g. "compres" -> "compress", "pfd" -> "pdf", "wepb" -> "webp").
    private static func isWithinEditDistanceOneOrTransposition(_ a: String, _ b: String) -> Bool {
        let ac = Array(a)
        let bc = Array(b)
        if abs(ac.count - bc.count) > 1 { return false }
        // Adjacent transposition check (same length, 2 swapped neighbors)
        if ac.count == bc.count && ac.count >= 3 {
            var diffs: [Int] = []
            for idx in 0..<ac.count where ac[idx] != bc[idx] {
                diffs.append(idx)
                if diffs.count > 2 { break }
            }
            if diffs.count == 2 && diffs[1] == diffs[0] + 1 && ac[diffs[0]] == bc[diffs[1]] && ac[diffs[1]] == bc[diffs[0]] {
                return true
            }
        }
        var i = 0, j = 0, edits = 0
        while i < ac.count && j < bc.count {
            if ac[i] == bc[j] {
                i += 1; j += 1
            } else {
                edits += 1
                if edits > 1 { return false }
                if ac.count > bc.count {
                    i += 1
                } else if bc.count > ac.count {
                    j += 1
                } else {
                    i += 1; j += 1
                }
            }
        }
        if i < ac.count || j < bc.count { edits += 1 }
        return edits <= 1
    }

    /// Decomposes Hangul syllables into Jamo scalar codes (초성/중성/종성) so Korean typos like
    /// "압춧" -> "압축", "배꼉" -> "배경", "자맊" -> "자막" match cleanly within Jamo edit distance 1.
    private static func decomposeHangulJamo(_ text: String) -> [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity(text.count * 3)
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v >= 0xAC00 && v <= 0xD7A3 {
                let base = v - 0xAC00
                let cho = base / 588
                let jung = (base % 588) / 28
                let jong = base % 28
                out.append(0x1100 + cho)
                out.append(0x1161 + jung)
                if jong != 0 {
                    out.append(0x11A7 + jong)
                }
            } else {
                out.append(v)
            }
        }
        return out
    }

    private static func isWithinHangulJamoDistanceOne(_ a: String, _ b: String) -> Bool {
        guard a.count >= 2, b.count >= 2, abs(a.count - b.count) <= 1 else { return false }
        // Zero-allocation fast-reject: compare first Hangul initial consonant before decomposing into [UInt32]
        if let fa = a.unicodeScalars.first?.value, let fb = b.unicodeScalars.first?.value {
            let ca: UInt32 = (fa >= 0xAC00 && fa <= 0xD7A3) ? ((fa - 0xAC00) / 588) : fa
            let cb: UInt32 = (fb >= 0xAC00 && fb <= 0xD7A3) ? ((fb - 0xAC00) / 588) : fb
            guard ca == cb else { return false }
        }
        let aj = decomposeHangulJamo(a)
        let bj = decomposeHangulJamo(b)
        guard aj.count >= 4, bj.count >= 4, abs(aj.count - bj.count) <= 1 else { return false }
        guard aj[0] == bj[0] else { return false }
        var i = 0, j = 0, edits = 0
        while i < aj.count && j < bj.count {
            if aj[i] == bj[j] {
                i += 1; j += 1
            } else {
                edits += 1
                if edits > 1 { return false }
                if aj.count > bj.count {
                    i += 1
                } else if bj.count > aj.count {
                    j += 1
                } else {
                    i += 1; j += 1
                }
            }
        }
        if i < aj.count || j < bj.count { edits += 1 }
        return edits <= 1
    }

    private static var cachedLemmas: [String: [String]] = [:]

    /// Uses Apple's on-device `NaturalLanguage.NLTagger` to lemmatize English query tokens
    /// with O(1) memoization so repeated keystrokes never re-allocate NLTagger.
    private static func lemmatizeTokens(_ query: String) -> [String] {
        if let cached = cachedLemmas[query] { return cached }
        let hasLongASCIIWord = query.split(whereSeparator: { !$0.isLetter }).contains { $0.count >= 4 && $0.allSatisfy(\.isASCII) }
        guard hasLongASCIIWord else {
            return query.split(whereSeparator: { $0.isWhitespace }).map { String($0).lowercased() }
        }
        var lemmas: [String] = []
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = query
        tagger.enumerateTags(
            in: query.startIndex..<query.endIndex,
            unit: .word,
            scheme: .lemma,
            options: [.omitPunctuation, .omitWhitespace]
        ) { tag, range in
            let raw = String(query[range]).lowercased()
            let resolved = (tag?.rawValue.lowercased()).flatMap { $0.isEmpty ? nil : $0 } ?? raw
            if !resolved.isEmpty {
                lemmas.append(resolved)
            }
            return true
        }
        if cachedLemmas.count > 256 { cachedLemmas.removeAll() }
        cachedLemmas[query] = lemmas
        return lemmas
    }

    /// Strips common Korean particles (조사) and polite/imperative verb suffixes (어미)
    /// so natural phrases like "배경을", "압축해줘", "모자이크로" normalize cleanly to their core stem.
    private static func normalizedKoreanStem(_ token: String) -> String {
        guard token.count >= 2, !token.allSatisfy(\.isASCII) else { return token }
        let suffixes = [
            "해주세요", "해줘요", "만들어줘", "바꿔줘", "줄여줘", "뽑아줘", "합쳐줘", "나눠줘",
            "해줘", "해서", "하고", "하기", "시켜", "으로", "에서", "까지", "부터",
            "을", "를", "이", "가", "은", "는", "로", "에", "와", "과", "도", "만", "해"
        ]
        for suffix in suffixes where token.hasSuffix(suffix) && token.count > suffix.count + 1 {
            return String(token.dropLast(suffix.count))
        }
        return token
    }

    /// Computes a lightweight relevance boost from probed Vision/AVFoundation/PDFKit/NaturalLanguage
    /// attachment signals so typing generic queries (e.g. "보정", "공유", "텍스트") elevates the most
    /// contextually accurate workflow for the currently attached files.
    private func signalRelevanceBoost(for id: String, keywords: [String], category: StudioSuggestionCategory) -> Int {
        let s = attachedFileSignals
        var boost = 0
        if s.hasFacesInImage && (id.contains("bokeh") || id.contains("privacy") || id.contains("idphoto")) {
            boost += 5
        }
        if s.hasMultipleSubjectsInImage && id.contains("separate-subjects") {
            boost += 8
        }
        if s.hasTableInImage && (id.contains("table") || id.contains("doc-markdown")) {
            boost += 8
        }
        if s.hasListInImage && id.contains("doc-markdown") {
            boost += 5
        }
        if s.hasBarcodeInImage && (id.contains("qr") || id.contains("barcode")) {
            boost += 6
        }
        if (s.hasDocumentInImage || s.hasTextInImage) && (id.contains("ocr") || id.contains("scan") || id.contains("table") || id.contains("doc-markdown")) {
            boost += 5
        }
        if (s.isQuietAudio || s.hasLongLeadingSilence) && (id.contains("voice-clarity") || id.contains("clean") || id.contains("silence") || id.contains("normalize")) {
            boost += 7
        }
        if s.isLosslessAudio && (id.contains("mp3") || id.contains("m4a") || id.contains("compress") || id.contains("convert")) {
            boost += 5
        }
        if !s.semanticTopicTags.isEmpty {
            let tags = Set(s.semanticTopicTags)
            if (tags.contains("study") || tags.contains("lecture") || tags.contains("research")) && (id.contains("flashcards") || id.contains("slides") || id.contains("mindmap")) {
                boost += 6
            }
            if (tags.contains("contract") || tags.contains("legal")) && (id.contains("redact") || id.contains("metrics") || id.contains("summarize")) {
                boost += 6
            }
            if (tags.contains("invoice") || tags.contains("receipt") || tags.contains("finance")) && (id.contains("table") || id.contains("doc-markdown") || id.contains("csv")) {
                boost += 6
            }
        }
        if s.hasTransparentPNG && (id.contains("sticker") || id.contains("iconset") || id.contains("solid-bg")) {
            boost += 5
        }
        if s.isPanoramaImage && (id.contains("carousel") || id.contains("split")) {
            boost += 5
        }
        if s.hasAnimatedImage && id.contains("anim-frames") {
            boost += 6
        }
        if s.hasLowResImage && id.contains("upscale") {
            boost += 5
        }
        if s.isTiltedHorizon && (id.contains("horizon") || id.contains("pro-enhance")) {
            boost += 7
        }
        if s.hasActualGPS && (id.contains("exif") || id.contains("privacy")) {
            boost += 6
        } else if s.hasImageWithGPSOrEXIF && (id.contains("exif") || id.contains("privacy") || id.contains("date-stamp")) {
            boost += 4
        }
        if s.hasBurstPhotoBatch && id.contains("best") {
            boost += 6
        }
        if s.isHighRes4KVideo && (id.contains("4k") || id.contains("compress") || id.contains("1080")) {
            boost += 5
        }
        if s.isHighFrameRateVideo && (id.contains("slow") || id.contains("speed")) {
            boost += 6
        }
        if s.isHDRVideo && (id.contains("mp4") || id.contains("compress")) {
            boost += 4
        }
        if s.isUltraHighResImage && (id.contains("webp") || id.contains("resize") || id.contains("avif")) {
            boost += 5
        }
        if s.hasLargeVideo && id.contains("compress") {
            boost += 4
        }
        if !s.videoHasAudioTrack && hasVideos && (id.contains("transcribe") || id.contains("mute") || id.contains("sound")) {
            boost -= 8
        }
        if s.hasScannedPDF && (id.contains("searchable") || id.contains("ocr")) {
            boost += 6
        }
        if s.hasLockedPDF && (id.contains("lock") || id.contains("unlock")) {
            boost += 6
        }
        if s.hasSensitivePIIInDocument && (id.contains("redact") || id.contains("privacy")) {
            boost += 7
        }
        if s.maxPDFPages >= 4 && (id.contains("slides") || id.contains("handout") || id.contains("flashcards") || id.contains("study")) {
            boost += 5
        }
        if s.hasFacesInImage && (id.contains("depth-bokeh") || id.contains("studio-backdrop") || id.contains("color-pop")) {
            boost += 6
        }
        let topicSet = Set(s.semanticTopicTags)
        if (s.detectedFilenameIntent == "eventPoster" || topicSet.contains("event") || topicSet.contains("travel")) && id.contains("calendar") {
            boost += 7
        }
        if (topicSet.contains("study") || topicSet.contains("lecture") || topicSet.contains("research")) && id.contains("study") {
            boost += 7
        }
        if s.csvRowCount > 0 && (id.contains("chart") || id.contains("pie") || id.contains("line") || id.contains("dashboard")) {
            boost += 6
        }
        if s.hasTabularDataset && id.contains("dashboard") {
            boost += 8
        }
        if s.hasReceiptOrExpenseBatch && id.contains("expense") {
            boost += 9
        }
        if s.hasTravelGeoPhotoBatch && id.contains("travel-journal") {
            boost += 9
        }
        if s.hasDesignOrBrandImage && id.contains("brand-color-system") {
            boost += 8
        }
        if s.hasMultiSpeakerOrInterviewAudio && id.contains("shownotes") {
            boost += 8
        }
        if s.hasForeignLanguageDocument && id.contains("translate") {
            boost += 8
        }
        if s.isLongPodcastOrLectureAudio && (id.contains("audiogram") || id.contains("chapters") || id.contains("notes") || id.contains("shownotes")) {
            boost += 7
        }
        if s.isLongFormDocument && (id.contains("briefing") || id.contains("slides") || id.contains("summarize")) {
            boost += 6
        }
        if s.subtitleCueCount > 0 && (id.contains("sub") || id.contains("sync")) {
            boost += 5
        }
        if s.videoHasTalkingFace && (id.contains("reframe") || id.contains("jumpcut") || id.contains("sub")) {
            boost += 8
        }
        if s.videoHasOnScreenText && (id.contains("storyboard") || id.contains("chapters") || id.contains("summary")) {
            boost += 8
        }
        if s.isLikelyMusicOrInstrumental {
            if id.contains("ringtone") || id.contains("waveform") || id.contains("loudness") || id.contains("sound-highlight") {
                boost += 9
            } else if id.contains("notes") || id.contains("transcribe") || id.contains("shownotes") || id.contains("meeting") {
                boost -= 10
            }
        }
        if s.hasDatesOrScheduleInDocument && (id.contains("calendar") || id.contains("ics")) {
            boost += 9
        }
        if s.hasContactDetailsInDocument && (id.contains("vcard") || id.contains("contact") || id.contains("redact")) {
            boost += 8
        }
        if s.isSourceCodeDocument && (id.contains("code-architecture") || id.contains("knowledge-graph")) {
            boost += 11
        }
        if (s.hasActualGPS || s.videoHasGPSLocation || s.hasTravelGeoPhotoBatch) && id.contains("geo-route") {
            boost += 10
        }
        if s.hasFacesInImage && id.contains("spatial-usdz") {
            boost += 8
        }
        if (s.hasHighContrastFlatGraphic || s.hasTransparentPNG || s.hasDesignOrBrandImage) && id.contains("vector-svg") {
            boost += 11
        }
        if (s.isLongFormDocument || s.maxPDFPages >= 3) && id.contains("epub") {
            boost += 10
        }
        if s.hasCameraEXIFTelemetry && id.contains("lut") {
            boost += 9
        }
        if s.hasColorLUTFile && id.contains("apply-lut") {
            boost += 12
        }
        if (s.estimatedAudioBPM > 0 || s.isLikelyMusicOrInstrumental) && id.contains("beat-visualizer") {
            boost += 11
        }
        if s.hasMeetingTranscriptSignals && id.contains("kanban") {
            boost += 11
        }
        if s.isStaticScreenOrSlideVideo && (id.contains("storyboard") || id.contains("chapters") || id.contains("speed")) {
            boost += 7
        }
        if (s.isMelodicMusic || s.estimatedMusicalKey != nil) && id.contains("audio-midi") {
            boost += 12
        }
        if s.hasMIDIFile && id.contains("midi-audio") {
            boost += 14
        }
        if s.hasCenterPannedVocals && id.contains("stem-sep") {
            boost += 13
        }
        if (s.isLikelyMusicOrInstrumental || s.isMelodicMusic) && id.contains("spatial-8d") {
            boost += 10
        }
        if (s.hasFacesInImage || !s.hasDocumentInImage && !s.hasScreenshotLikeImage) && id.contains("depth-parallax") {
            boost += s.hasFacesInImage ? 11 : 6
        }
        if s.hasBeforeAfterPhotoPair && id.contains("wipe-reveal") {
            boost += 12
        }
        if s.hasFontFile && id.contains("font-specimen") {
            boost += 14
        }
        if s.isMultiDocumentResearchCorpus && id.contains("research-matrix") {
            boost += 13
        }
        if s.isHapticFriendlyAudio && id.contains("haptic") {
            boost += 14
        }
        if (s.hasLightDarkWallpaperPair || s.isHighAestheticPhoto) && id.contains("dynamic-wallpaper") {
            boost += s.hasLightDarkWallpaperPair ? 16 : 9
        }
        if (s.hasFullBodyPoseInImage || s.hasFullBodyPoseInVideo) && id.contains("body-pose") {
            boost += 15
        }
        if s.isBlurryOrSoftPhoto && id.contains("upscale") {
            boost += 12
        }
        if (s.hasLRCFile || s.subtitleCueCount > 0 || s.hasCenterPannedVocals) && id.contains("lyric") {
            boost += (s.hasLRCFile || s.subtitleCueCount > 0) ? 15 : 8
        }
        if (s.isLikelyMusicOrInstrumental || s.isQuietAudio) && (id.contains("master") || id.contains("lofi") || id.contains("slowed")) {
            boost += 9
        }
        if s.hasSQLiteFile && id.contains("sqlite") {
            boost += 16
        }
        if (s.hasDesignOrBrandImage || s.isHighAestheticPhoto) && id.contains("swatch-ase") {
            boost += 11
        }
        if s.hasCameraRAWFile && id.contains("raw-") {
            boost += 18
        }
        if (s.hasWalletPassFile || s.hasTicketOrBoardingPassSignal) && id.contains("wallet-pass") {
            boost += s.hasWalletPassFile ? 18 : 14
        }
        if (s.hasMusicXMLFile || s.hasMIDIFile || s.isMelodicMusic) && id.contains("musicxml") {
            boost += (s.hasMusicXMLFile || s.hasMIDIFile) ? 16 : 10
        }
        if (s.hasAnkiDeckFile || s.isLongFormDocument || s.hasTabularDataset) && id.contains("anki") {
            boost += s.hasAnkiDeckFile ? 18 : 9
        }
        if (s.isLongExposureCandidateVideo || s.hasMotionBurstImages || s.hasBurstPhotoBatch) && (id.contains("long-exposure") || id.contains("light-trails") || id.contains("chrono")) {
            boost += 14
        }
        if (s.hasVersionedDocumentPair || s.isSourceCodeDocument) && id.contains("unified-diff") {
            boost += 15
        }
        if (s.hasPlistFile || s.hasStringCatalogFile) && (id.contains("plist") || id.contains("xcstrings")) {
            boost += 18
        }
        if (s.hasExcelXLSXFile || s.hasTabularDataset || s.hasSQLiteFile) && id.contains("xlsx") {
            boost += s.hasExcelXLSXFile ? 19 : 13
        }
        if (s.hasWordDOCXFile || s.isLongFormDocument) && id.contains("docx") {
            boost += s.hasWordDOCXFile ? 19 : 11
        }
        if s.hasEncryptedVaultFile && id.contains("vault-unlock") {
            boost += 20
        }
        if s.hasInvisibleImageSeal && id.contains("seal-verify") {
            boost += 20
        }
        if s.hasCertificateFile && id.contains("cert-") {
            boost += 20
        }
        if (s.hasJupyterNotebookFile || s.hasTabularDataset) && id.contains("ipynb") {
            boost += s.hasJupyterNotebookFile ? 20 : 12
        }
        if s.hasEmailEMLFile && id.contains("eml-") {
            boost += 20
        }
        if s.hasComicCBZFile && id.contains("cbz-") {
            boost += 20
        }
        if (s.hasMermaidFile || s.isSourceCodeDocument) && id.contains("mermaid") {
            boost += s.hasMermaidFile ? 19 : 12
        }
        if s.hasStructuredConfigFile && id.contains("config-") {
            boost += 18
        }
        if s.hasPresentationPPTXFile && id.contains("pptx-") {
            boost += 20
        }
        if s.hasChordProFile && id.contains("chordpro-") {
            boost += 20
        }
        if s.hasOPMLFile && id.contains("opml-") {
            boost += 20
        }
        if s.hasBibliographyFile && id.contains("bib-") {
            boost += 20
        }
        if s.hasHARTraceFile && id.contains("har-") {
            boost += 22
        }
        if s.hasICCProfileFile && id.contains("icc-") {
            boost += 20
        }
        if s.hasLaTeXFile && id.contains("latex-") {
            boost += 20
        }
        if s.hasRSSFeedFile && id.contains("rss-") {
            boost += 20
        }
        if s.isLosslessAudio && id.contains("spectrogram") {
            boost += 15
        }
        if s.detectedAnimalSubject != nil && id.contains("sticker") {
            boost += 10
        }
        let affinity = StudioWorkspaceModel.savedCategoryAffinity()[category.rawValue] ?? 0
        if affinity >= 3 {
            boost += min(3, affinity / 3)
        }
        return boost
    }

    /// Synthesizes live parameterized suggestions directly from numbers, formats, aspect ratios,
    /// speeds, or target languages detected in the user's partial typing.
    private func dynamicParameterizedSuggestions(for normalizedQuery: String) -> [StudioSuggestionItem] {
        var dynamicItems: [StudioSuggestionItem] = []

        // 0. 10-Language Directional Conversion Grammar Resolver ("csv -> xlsx", "pdf to docx", "json을 yaml로", "ipynbからpy", "eml转pdf")
        if let dirItem = directionalConversionSuggestion(for: normalizedQuery) {
            dynamicItems.append(dirItem)
        }

        // 0b. Spectrogram palette/scale quick resolver while typing "spectrogram" / "스펙트로그램" / "スペクトログラム" / "频谱图"
        if satisfies(.audio) && (normalizedQuery.contains("spectro") || normalizedQuery.contains("스펙트로") || normalizedQuery.contains("スペクトロ") || normalizedQuery.contains("频谱") || normalizedQuery.contains("頻譜")) {
            let palette: String? = normalizedQuery.contains("aurora") ? "Aurora"
                : (normalizedQuery.contains("viridis") ? "Viridis"
                   : (normalizedQuery.contains("ice") ? "Ice" : (normalizedQuery.contains("magma") ? "Magma" : nil)))
            let isLinear = normalizedQuery.contains("linear") || normalizedQuery.contains("선형")
            if let palette {
                let scaleLbl = isLinear ? "Linear" : "Log"
                dynamicItems.append(StudioSuggestionItem(
                    id: "dyn-spec-\(palette.lowercased())-\(scaleLbl.lowercased())",
                    prompt: String(localized: "Render a \(palette) \(scaleLbl)-scale FFT forensic spectrogram (.png)"),
                    siriHint: String(localized: "\"Analyze audio spectrogram in Studio\"")
                ))
            }
        }

        // 0c. Inline AES-256-GCM vault encryption with quoted passphrase extraction
        if satisfies(.anyAttachedFile) && (normalizedQuery.contains("vault") || normalizedQuery.contains("aes") || normalizedQuery.contains("encrypt") || normalizedQuery.contains("암호화") || normalizedQuery.contains("볼트") || normalizedQuery.contains("暗号化") || normalizedQuery.contains("加密")) {
            if let rx = try? NSRegularExpression(pattern: #"["'“”]([^"'“”]{4,48})["'“”]"#),
               let m = rx.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let r = Range(m.range(at: 1), in: normalizedQuery) {
                let pw = String(normalizedQuery[r])
                if attachedFileSignals.hasEncryptedVaultFile {
                    dynamicItems.append(StudioSuggestionItem(
                        id: "dyn-vault-unlock-pw",
                        prompt: String(localized: "Unlock this AES-256 vault using passphrase \"\(pw)\""),
                        siriHint: String(localized: "\"Unlock encrypted Studio vault\"")
                    ))
                } else {
                    dynamicItems.append(StudioSuggestionItem(
                        id: "dyn-vault-lock-pw",
                        prompt: String(localized: "Encrypt attached file(s) into an AES-256 vault with passphrase \"\(pw)\""),
                        siriHint: String(localized: "\"Encrypt file in AES-256 vault\"")
                    ))
                }
            }
        }

        // 1. Target size in MB (e.g. "5mb", "25 mb", "8메가")
        if satisfies(.video) {
            if let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(?:mb|메가)"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let numRange = Range(match.range(at: 1), in: normalizedQuery),
               let mbVal = Double(normalizedQuery[numRange]), mbVal >= 1, mbVal <= 4096 {
                let mbStr = mbVal.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(mbVal))" : String(format: "%.1f", mbVal)
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-mb-\(mbStr)",
                        prompt: String(localized: "Compress video under \(mbStr) MB for sharing"),
                        siriHint: String(localized: "\"Compress video under \(mbStr) MB with MyConverter\"")
                    )
                )
            }
        }

        // 2. Playback speed across 10 languages (e.g. "1.5x", "2배속", "1.5倍", "2x")
        if satisfies(.audioOrVideo) {
            if let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(?:x|×|배속|배|倍速|倍)"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let numRange = Range(match.range(at: 1), in: normalizedQuery),
               let speed = Double(normalizedQuery[numRange]), speed >= 0.25, speed <= 4.0 {
                let speedStr = speed.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(speed))" : String(format: "%.2g", speed)
                let prompt = satisfies(.video)
                    ? String(localized: "Adjust video playback speed to \(speedStr)×")
                    : String(localized: "Adjust audio playback speed to \(speedStr)×")
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-speed-\(speedStr)",
                        prompt: prompt,
                        siriHint: prompt
                    )
                )
            }
        }

        // 3. Explicit aspect ratio (9:16, 16:9, 1:1, 4:5, 4:3)
        for ratio in ["9:16", "16:9", "1:1", "4:5", "4:3"] where normalizedQuery.contains(ratio) {
            if satisfies(.video) {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-vratio-\(ratio)",
                        prompt: String(localized: "Reframe video to \(ratio) with blurred background"),
                        siriHint: String(localized: "\"Reframe video to \(ratio) in Studio\"")
                    )
                )
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-vcrop-\(ratio)",
                        prompt: String(localized: "Center-crop video to fill \(ratio) with zero borders"),
                        siriHint: String(localized: "\"Crop video to \(ratio) in Studio\"")
                    )
                )
            } else if satisfies(.image) {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-icrop-\(ratio)",
                        prompt: String(localized: "Smart-crop image around the subject to \(ratio)"),
                        siriHint: String(localized: "\"Smart crop image to \(ratio) in Studio\"")
                    )
                )
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-ipad-\(ratio)",
                        prompt: String(localized: "Fit image into \(ratio) canvas without cropping"),
                        siriHint: String(localized: "\"Fit image to \(ratio) in Studio\"")
                    )
                )
            }
        }

        // 4. Explicit target language while typing across all 10 supported app languages
        let langPairs: [(triggers: [String], display: String)] = [
            (["english", "영어", "영문", "英語", "英语", "englisch", "inglés", "anglais", "inglese", "inglês"], String(localized: "English")),
            (["japanese", "일본어", "일어", "日本語", "日语", "日語", "japanisch", "japonés", "japonais", "giapponese", "japonês"], String(localized: "Japanese")),
            (["korean", "한국어", "한글", "韓国語", "韩语", "韓語", "koreanisch", "coreano", "coréen"], String(localized: "Korean")),
            (["chinese", "중국어", "中国語", "中文", "汉语", "漢語", "chinesisch", "chino", "chinois", "cinese", "chinês"], String(localized: "Chinese")),
            (["spanish", "스페인어", "スペイン語", "西班牙语", "西班牙語", "spanisch", "español", "espagnol", "spagnolo", "espanhol"], String(localized: "Spanish")),
            (["french", "프랑스어", "フランス語", "法语", "法語", "französisch", "francés", "français", "francese", "francês"], String(localized: "French")),
            (["german", "독일어", "ドイツ語", "德语", "德語", "deutsch", "alemán", "allemand", "tedesco", "alemão"], String(localized: "German")),
            (["italian", "이탈리아어", "イタリア語", "意大利语", "義大利語", "italienisch", "italiano", "italien"], String(localized: "Italian")),
            (["portuguese", "포르투갈어", "ポルトガル語", "葡萄牙语", "葡萄牙語", "portugiesisch", "portugués", "portugais", "portoghese", "português"], String(localized: "Portuguese"))
        ]
        if satisfies(.pdf) || satisfies(.text) || satisfies(.image) || satisfies(.audioOrVideo) {
            for pair in langPairs where pair.triggers.contains(where: { normalizedQuery.contains($0) }) {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-lang-\(pair.display)",
                        prompt: String(localized: "Translate this content naturally into \(pair.display)"),
                        siriHint: String(localized: "\"Translate file into \(pair.display) with Studio\"")
                    )
                )
                break
            }
        }

        // 5. Explicit target format tokens
        if satisfies(.image) {
            for (token, label) in [("webp", "WebP"), ("avif", "AVIF"), ("heic", "HEIC"), ("png", "PNG"), ("jpg", "JPEG"), ("jpeg", "JPEG")] {
                if normalizedQuery == token || normalizedQuery.hasSuffix(" \(token)") || normalizedQuery.hasPrefix("\(token) ") {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-imgfmt-\(token)",
                            prompt: String(localized: "Convert and optimize images to \(label)"),
                            siriHint: String(localized: "\"Convert images to \(label) with MyConverter\"")
                        )
                    )
                }
            }
        }
        if satisfies(.audioOrVideo) {
            for (token, label) in [("flac", "FLAC"), ("wav", "WAV"), ("mp3", "MP3"), ("m4a", "M4A"), ("opus", "Opus")] {
                if normalizedQuery == token || normalizedQuery.hasSuffix(" \(token)") || normalizedQuery.hasPrefix("\(token) ") {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-audfmt-\(token)",
                            prompt: String(localized: "Extract or convert audio to \(label)"),
                            siriHint: String(localized: "\"Convert audio to \(label) with MyConverter\"")
                        )
                    )
                }
            }
        }

        // 6. Time / duration values across all 10 app languages (e.g. "15초", "30s", "10秒", "20 Sekunden", "15 segundos")
        if satisfies(.audioOrVideo) {
            if let regex = try? NSRegularExpression(pattern: #"(\d+)\s*(?:초|秒|sec|secs|seconds|sek|sekunden|segundos|secondes|secondi|s\b)"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let numRange = Range(match.range(at: 1), in: normalizedQuery),
               let secs = Int(normalizedQuery[numRange]), secs >= 2, secs <= 600 {
                if satisfies(.video) {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-vtrim-\(secs)",
                            prompt: String(localized: "Trim the first \(secs) seconds of this video"),
                            siriHint: String(localized: "\"Trim video clip with MyConverter\"")
                        )
                    )
                    if secs <= 30 {
                        dynamicItems.append(
                            StudioSuggestionItem(
                                id: "dyn-vhl-\(secs)",
                                prompt: String(localized: "Extract a \(secs)-second AI highlight clip"),
                                siriHint: String(localized: "\"Extract AI video highlight with Studio\"")
                            )
                        )
                    }
                } else {
                    if secs <= 30 {
                        dynamicItems.append(
                            StudioSuggestionItem(
                                id: "dyn-aring-\(secs)",
                                prompt: String(localized: "Create a \(secs)-second iPhone ringtone (.m4r)"),
                                siriHint: String(localized: "\"Create iPhone ringtone in Studio\"")
                            )
                        )
                    }
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-atrim-\(secs)",
                            prompt: String(localized: "Trim the first \(secs) seconds of this audio"),
                            siriHint: String(localized: "\"Trim audio in Studio\"")
                        )
                    )
                }
            }
        }

        // 7. Resolution / upscale targets (4k, 1080p, 720p, 2배, 4배)
        if satisfies(.image) {
            for (token, resLabel) in [("4k", "4K"), ("1440", "1440p"), ("1080", "1080p"), ("720", "720p")] where normalizedQuery.contains(token) {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-imgres-\(resLabel)",
                        prompt: String(localized: "Resize and optimize image to \(resLabel)"),
                        siriHint: String(localized: "\"Resize images with MyConverter\"")
                    )
                )
                break
            }
            if normalizedQuery.contains("2배") || normalizedQuery.contains("4배") || normalizedQuery.contains("2x") || normalizedQuery.contains("4x") {
                let scaleStr = (normalizedQuery.contains("4배") || normalizedQuery.contains("4x")) ? "4×" : "2×"
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-upscale-\(scaleStr)",
                        prompt: String(localized: "Upscale \(scaleStr) and denoise for sharper detail"),
                        siriHint: String(localized: "\"Upscale and denoise image in Studio\"")
                    )
                )
            }
        }

        // 8. Rotation angle (90, 180, 270)
        if satisfies(.video) || satisfies(.image) || satisfies(.pdf) {
            for deg in [90, 180, 270] where normalizedQuery.contains("\(deg)") {
                let prompt: String = if satisfies(.video) {
                    String(localized: "Rotate video \(deg)° clockwise")
                } else if satisfies(.pdf) {
                    String(localized: "Rotate all PDF pages \(deg)° clockwise")
                } else {
                    String(localized: "Rotate image \(deg)° clockwise")
                }
                dynamicItems.append(StudioSuggestionItem(id: "dyn-rot-\(deg)", prompt: prompt, siriHint: prompt))
                break
            }
        }

        // 9. Split / slide / frame counts (e.g. "3등분", "5장", "8슬라이드")
        if let regex = try? NSRegularExpression(pattern: #"(\d+)\s*(?:등분|분할|조각|슬라이드|장|프레임|parts|clips|slides|frames)"#, options: .caseInsensitive),
           let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
           let numRange = Range(match.range(at: 1), in: normalizedQuery),
           let count = Int(normalizedQuery[numRange]), count >= 2, count <= 12 {
            if satisfies(.video) && count <= 6 && (normalizedQuery.contains("등분") || normalizedQuery.contains("분할") || normalizedQuery.contains("part") || normalizedQuery.contains("clip")) {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-vsplit-\(count)",
                        prompt: String(localized: "Split this video into \(count) equal-length clips"),
                        siriHint: String(localized: "\"Split video into equal clips in Studio\"")
                    )
                )
            } else if satisfies(.video) && (normalizedQuery.contains("프레임") || normalizedQuery.contains("frame")) {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-vstory-\(count)",
                        prompt: String(localized: "Build a \(count)-frame storyboard contact sheet"),
                        siriHint: String(localized: "\"Create video storyboard in Studio\"")
                    )
                )
            } else if (satisfies(.pdf) || satisfies(.text)) && count <= 10 && (normalizedQuery.contains("슬라이드") || normalizedQuery.contains("slide") || normalizedQuery.contains("장")) {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-slides-\(count)",
                        prompt: String(localized: "Turn this into a \(count)-slide 16:9 presentation deck"),
                        siriHint: String(localized: "\"Create slide deck with Studio\"")
                    )
                )
            }
        }

        // 10. Destination / Use-case multi-step workflow synthesis
        let useCaseMap: [(triggers: [String], builder: () -> StudioSuggestionItem?)] = [
            (["쇼츠", "릴스", "틱톡", "shorts", "reels", "tiktok"], {
                if self.satisfies(.video) {
                    return StudioSuggestionItem(
                        id: "uc-shorts-vid",
                        prompt: String(localized: "Cut silent pauses, reframe 9:16, and burn subtitles"),
                        siriHint: String(localized: "\"Prepare vertical Shorts video in Studio\"")
                    )
                }
                if self.satisfies(.image) {
                    return StudioSuggestionItem(
                        id: "uc-shorts-img",
                        prompt: String(localized: "Fit image into 9:16 canvas with blurred background"),
                        siriHint: String(localized: "\"Fit image to 9:16 in Studio\"")
                    )
                }
                return nil
            }),
            (["쇼핑몰", "상품", "제품", "product", "ecommerce", "store"], {
                guard self.satisfies(.image) else { return nil }
                return StudioSuggestionItem(
                    id: "uc-product-img",
                    prompt: String(localized: "Remove background and fit on a clean white 1:1 square"),
                    siriHint: String(localized: "\"Prepare product photo in Studio\"")
                )
            }),
            (["인스타", "instagram", "피드", "카드뉴스", "carousel"], {
                if self.satisfies(.image) {
                    return StudioSuggestionItem(
                        id: "uc-insta-img",
                        prompt: String(localized: "Smart-crop to 4:5 and frame with a clean aesthetic border"),
                        siriHint: String(localized: "\"Prepare Instagram photo in Studio\"")
                    )
                }
                if self.satisfies(.pdf) || self.satisfies(.text) {
                    return StudioSuggestionItem(
                        id: "uc-insta-doc",
                        prompt: String(localized: "Summarize into a 5-slide 4:5 Instagram carousel"),
                        siriHint: String(localized: "\"Create social carousel with Studio\"")
                    )
                }
                return nil
            }),
            (["공부", "시험", "암기", "study", "exam", "quiz", "강의", "lecture", "勉強", "学習", "学习", "學習", "lernen", "estudi", "étudi", "studi"], {
                if self.satisfies(.pdf) || self.satisfies(.text) {
                    return StudioSuggestionItem(
                        id: "uc-study-doc",
                        prompt: String(localized: "Summarize key concepts and create printable Q&A flashcards"),
                        siriHint: String(localized: "\"Create flashcards PDF with Studio\"")
                    )
                }
                if self.satisfies(.audioOrVideo) {
                    return StudioSuggestionItem(
                        id: "uc-study-av",
                        prompt: String(localized: "Transcribe lecture and organize into key study notes"),
                        siriHint: String(localized: "\"Create study notes in Studio\"")
                    )
                }
                return nil
            }),
            (["회의", "미팅", "meeting", "minutes", "会議", "議事録", "会议", "會議", "besprechung", "reunión", "réunion", "riunione", "reunião"], {
                guard self.satisfies(.audioOrVideo) || self.satisfies(.text) || self.satisfies(.pdf) else { return nil }
                return StudioSuggestionItem(
                    id: "uc-meeting",
                    prompt: String(localized: "Transcribe and organize into structured meeting notes & action items"),
                    siriHint: String(localized: "\"Create meeting notes with Studio\"")
                )
            }),
            (["카톡", "디스코드", "이메일", "discord", "email", "slack", "공유", "共有", "分享", "teilen", "compartir", "partager", "condivid", "compartilhar"], {
                if self.satisfies(.video) {
                    return StudioSuggestionItem(
                        id: "uc-share-vid",
                        prompt: String(localized: "Compress video under 10 MB for fast sharing"),
                        siriHint: String(localized: "\"Compress video under 10 MB with MyConverter\"")
                    )
                }
                if self.satisfies(.pdf) {
                    return StudioSuggestionItem(
                        id: "uc-share-pdf",
                        prompt: String(localized: "Compress PDF and scrub hidden metadata for sharing"),
                        siriHint: String(localized: "\"Compress this PDF\"")
                    )
                }
                if self.satisfies(.image) {
                    return StudioSuggestionItem(
                        id: "uc-share-img",
                        prompt: String(localized: "Scrub GPS metadata and optimize to lightweight WebP"),
                        siriHint: String(localized: "\"Optimize image for sharing in Studio\"")
                    )
                }
                return nil
            }),
            (["블로그", "노션", "blog", "notion", "문서화"], {
                if self.satisfies(.image) {
                    return StudioSuggestionItem(
                        id: "uc-blog-img",
                        prompt: String(localized: "Frame in a presentation mockup and optimize to WebP"),
                        siriHint: String(localized: "\"Create screenshot mockup in Studio\"")
                    )
                }
                return nil
            }),
            (["발표", "피피티", "ppt", "keynote", "presentation", "プレゼン", "発表", "演示", "簡報", "präsentation", "presentación", "présentation", "presentazione", "apresentação"], {
                guard self.satisfies(.pdf) || self.satisfies(.text) || self.satisfies(.audioOrVideo) else { return nil }
                return StudioSuggestionItem(
                    id: "uc-deck",
                    prompt: String(localized: "Turn this content into a 5-slide 16:9 presentation deck"),
                    siriHint: String(localized: "\"Create slide deck with Studio\"")
                )
            })
        ]

        for entry in useCaseMap where entry.triggers.contains(where: { normalizedQuery.contains($0) }) {
            if let item = entry.builder() {
                dynamicItems.append(item)
            }
        }

        // 11. PDF page range across 10 languages (e.g. "1-3페이지", "2~5쪽", "1-4ページ", "pages 1-4", "Seiten 1-5")
        if satisfies(.pdf) {
            if let regex = try? NSRegularExpression(pattern: #"(\d+)\s*[-~]\s*(\d+)\s*(?:페이지|쪽|ページ|页|頁|seiten?|páginas?|pages?|pagine|p)?"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let r1 = Range(match.range(at: 1), in: normalizedQuery),
               let r2 = Range(match.range(at: 2), in: normalizedQuery),
               let startP = Int(normalizedQuery[r1]),
               let endP = Int(normalizedQuery[r2]),
               startP >= 1, endP >= startP, endP <= 999 {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-pdf-range-\(startP)-\(endP)",
                        prompt: String(localized: "Extract pages \(startP) to \(endP) into a new PDF"),
                        siriHint: String(localized: "\"Extract PDF pages in Studio\"")
                    )
                )
            }
        }

        // 12. Minute-based duration across 10 languages (e.g. "1분", "2min", "3分", "2 Minuten", "2 minutos")
        if satisfies(.audioOrVideo) {
            if let regex = try? NSRegularExpression(pattern: #"(\d+)\s*(?:분|分|min|mins|minutes|minuten|minutos|minuti)"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let numRange = Range(match.range(at: 1), in: normalizedQuery),
               let mins = Int(normalizedQuery[numRange]), mins >= 1, mins <= 60 {
                let prompt = satisfies(.video)
                    ? String(localized: "Trim the first \(mins) minute(s) of this video")
                    : String(localized: "Trim the first \(mins) minute(s) of this audio")
                dynamicItems.append(StudioSuggestionItem(id: "dyn-min-\(mins)", prompt: prompt, siriHint: prompt))
            }
        }

        // 13. Subtitle sync offset (e.g. "+1.5초", "-0.5s")
        if satisfies(.text) {
            if let regex = try? NSRegularExpression(pattern: #"([+-]\s*\d+(?:\.\d+)?)\s*(?:초|sec|s\b)?"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let numRange = Range(match.range(at: 1), in: normalizedQuery) {
                let offsetStr = normalizedQuery[numRange].replacingOccurrences(of: " ", with: "")
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-subsync-\(offsetStr)",
                        prompt: String(localized: "Shift subtitle timing by \(offsetStr)s to fix sync"),
                        siriHint: String(localized: "\"Shift subtitle timing in Studio\"")
                    )
                )
            }
        }

        // 14. FPS target for video or GIF (e.g. "15fps", "30fps", "60fps")
        if satisfies(.video) {
            if let regex = try? NSRegularExpression(pattern: #"(\d{2})\s*(?:fps|프레임)"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let numRange = Range(match.range(at: 1), in: normalizedQuery),
               let fps = Int(normalizedQuery[numRange]), fps >= 10, fps <= 60 {
                if fps <= 20 {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-gif-fps-\(fps)",
                            prompt: String(localized: "Convert video to a smooth \(fps)fps animated GIF"),
                            siriHint: String(localized: "\"Create animated GIF with MyConverter\"")
                        )
                    )
                } else {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-vid-fps-\(fps)",
                            prompt: String(localized: "Convert video to crisp \(fps)fps MP4"),
                            siriHint: String(localized: "\"Convert video to MP4 with MyConverter\"")
                        )
                    )
                }
            }
        }

        // 15. Quoted watermark text (e.g. "대외비", "CONFIDENTIAL")
        if satisfies(.image) || satisfies(.pdf) {
            if let regex = try? NSRegularExpression(pattern: #"[\"'“”]([^\"'“”]{2,24})[\"'“”]"#),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let textRange = Range(match.range(at: 1), in: normalizedQuery) {
                let stamp = String(normalizedQuery[textRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !stamp.isEmpty {
                    let prompt = satisfies(.pdf)
                        ? String(localized: "Add a \"\(stamp)\" watermark to every PDF page")
                        : String(localized: "Add a \"\(stamp)\" watermark to this image")
                    dynamicItems.append(StudioSuggestionItem(id: "dyn-wm-\(stamp.hashValue)", prompt: prompt, siriHint: prompt))
                }
            }
        }

        // 16. Image / PDF target size in KB or MB (e.g. "500kb", "2mb", "300KB")
        if satisfies(.image) || satisfies(.pdf) {
            if let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(kb|mb|킬로|메가)"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let numRange = Range(match.range(at: 1), in: normalizedQuery),
               let unitRange = Range(match.range(at: 2), in: normalizedQuery),
               let val = Double(normalizedQuery[numRange]), val >= 1 {
                let unitRaw = normalizedQuery[unitRange].lowercased()
                let isKB = unitRaw.hasPrefix("k") || unitRaw.contains("킬로")
                let valStr = val.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(val))" : String(format: "%.1f", val)
                let unitStr = isKB ? "KB" : "MB"
                if satisfies(.image) && (!satisfies(.pdf) || isKB) {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-imgsize-\(valStr)-\(unitStr)",
                            prompt: String(localized: "Compress and optimize image under \(valStr) \(unitStr) as WebP"),
                            siriHint: String(localized: "\"Optimize image to WebP with MyConverter\"")
                        )
                    )
                } else if satisfies(.pdf) {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-pdfsize-\(valStr)-\(unitStr)",
                            prompt: String(localized: "Compress this PDF to target under \(valStr) \(unitStr)"),
                            siriHint: String(localized: "\"Compress this PDF\"")
                        )
                    )
                }
            }
        }

        // 17. Explicit pixel dimensions for images (e.g. "1200x800", "800px", "가로 1000")
        if satisfies(.image) {
            if let regex = try? NSRegularExpression(pattern: #"(\d{2,4})\s*[x×]\s*(\d{2,4})"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let wRange = Range(match.range(at: 1), in: normalizedQuery),
               let hRange = Range(match.range(at: 2), in: normalizedQuery),
               let w = Int(normalizedQuery[wRange]), let h = Int(normalizedQuery[hRange]),
               w >= 32, h >= 32, w <= 8192, h <= 8192 {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-imgdim-\(w)x\(h)",
                        prompt: String(localized: "Resize image to \(w)×\(h) pixels cleanly"),
                        siriHint: String(localized: "\"Resize images with MyConverter\"")
                    )
                )
            } else if let regex = try? NSRegularExpression(pattern: #"(?:(\d{2,4})\s*(?:px|픽셀)|(?:가로|width)\s*(\d{2,4}))"#, options: .caseInsensitive),
                      let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)) {
                let matchedRange = Range(match.range(at: 1), in: normalizedQuery) ?? Range(match.range(at: 2), in: normalizedQuery)
                if let r = matchedRange, let px = Int(normalizedQuery[r]), px >= 32, px <= 8192 {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-imgpx-\(px)",
                            prompt: String(localized: "Resize image width to \(px)px preserving aspect ratio"),
                            siriHint: String(localized: "\"Resize images with MyConverter\"")
                        )
                    )
                }
            }
        }

        // 18. Audio bitrate target (e.g. "320k", "192kbps", "128kbps")
        if satisfies(.audioOrVideo) {
            if let regex = try? NSRegularExpression(pattern: #"(64|96|128|160|192|256|320)\s*(?:kbps|k\b)"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let brRange = Range(match.range(at: 1), in: normalizedQuery) {
                let br = String(normalizedQuery[brRange])
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-audbr-\(br)",
                        prompt: String(localized: "Convert audio to \(br) kbps MP3"),
                        siriHint: String(localized: "\"Convert audio to MP3 with MyConverter\"")
                    )
                )
            }
        }

        // 19. Single or enumerated PDF pages (e.g. "3페이지", "1,3,5쪽")
        if satisfies(.pdf) {
            if let regex = try? NSRegularExpression(pattern: #"(\d+(?:\s*,\s*\d+)+)\s*(?:페이지|쪽|p|pages?)?"#, options: .caseInsensitive),
               let match = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let listRange = Range(match.range(at: 1), in: normalizedQuery) {
                let pageList = normalizedQuery[listRange].replacingOccurrences(of: " ", with: "")
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-pdf-pages-\(pageList)",
                        prompt: String(localized: "Extract pages \(pageList) into a new PDF"),
                        siriHint: String(localized: "\"Extract PDF pages in Studio\"")
                    )
                )
            }
        }

        // 20. Typing-Flow Predictive Parameter-Slot Completions (file-size-aware compression, top-2 translation languages, non-redundant format conversion)
        let hasNumericDigit = normalizedQuery.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
        if satisfies(.video) && !hasNumericDigit {
            let compressCues = ["압축", "용량", "줄여", "compress", "shrink", "smaller", "圧縮", "压缩", "壓縮", "komprim", "comprim"]
            if compressCues.contains(where: { normalizedQuery.contains($0) }) {
                let fileMB = Double(attachedFileSignals.totalBytes) / 1_048_576.0
                let targets: [Int] = fileMB >= 50 ? [25, 10] : (fileMB >= 12 ? [10, 5] : [8, 5])
                for mb in targets {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-slot-mb-\(mb)",
                            prompt: String(localized: "Compress video under \(mb) MB for sharing"),
                            siriHint: String(localized: "\"Compress video under \(mb) MB with MyConverter\"")
                        )
                    )
                }
            }
        }

        let translateCues = ["번역", "translate", "翻訳", "翻译", "翻譯", "übersetz", "traduc", "tradui", "tradur", "traduz"]
        let alreadyNamedLang = dynamicItems.contains { $0.id.hasPrefix("dyn-lang-") }
        if !alreadyNamedLang && (satisfies(.pdf) || satisfies(.text) || satisfies(.image) || satisfies(.audioOrVideo)) && translateCues.contains(where: { normalizedQuery.contains($0) }) {
            let primaryTarget = Self.preferredTranslationTargetDisplayName(forDetectedDocLanguage: attachedFileSignals.detectedDocumentLanguage)
            let secondaryTarget: String = (primaryTarget == String(localized: "English")) ? String(localized: "Japanese") : String(localized: "English")
            for target in [primaryTarget, secondaryTarget] {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-slot-lang-\(target)",
                        prompt: String(localized: "Translate this content naturally into \(target)"),
                        siriHint: String(localized: "\"Translate file into \(target) with Studio\"")
                    )
                )
            }
        }

        let convertCues = ["변환", "바꿔", "포맷", "convert", "format", "変換", "转换", "轉換", "konvert", "convertir", "converti"]
        let alreadyNamedFmt = dynamicItems.contains { $0.id.hasPrefix("dyn-imgfmt-") || $0.id.hasPrefix("dyn-audfmt-") }
        if !alreadyNamedFmt && convertCues.contains(where: { normalizedQuery.contains($0) }) {
            let currentExts = Set(attachedFileSignals.attachedExtensions)
            if satisfies(.image) {
                for (ext, label) in [("webp", "WebP"), ("jpg", "JPEG"), ("png", "PNG"), ("heic", "HEIC")] where !currentExts.contains(ext) {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-slot-img-\(ext)",
                            prompt: String(localized: "Convert and optimize images to \(label)"),
                            siriHint: String(localized: "\"Convert images to \(label) with MyConverter\"")
                        )
                    )
                    if dynamicItems.count >= 4 { break }
                }
            } else if satisfies(.audio) {
                for (ext, label) in [("mp3", "MP3"), ("m4a", "M4A"), ("flac", "FLAC"), ("wav", "WAV")] where !currentExts.contains(ext) {
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-slot-aud-\(ext)",
                            prompt: String(localized: "Extract or convert audio to \(label)"),
                            siriHint: String(localized: "\"Convert audio to \(label) with MyConverter\"")
                        )
                    )
                    if dynamicItems.count >= 4 { break }
                }
            }
        }

        // Dynamic Target LUFS Mastering (e.g. "-14 lufs", "-16", "마스터링 -12")
        if satisfies(.audio) {
            if let regex = try? NSRegularExpression(pattern: #"-(\d{1,2})\s*(?:lufs|db|루프스)?"#, options: .caseInsensitive),
               (normalizedQuery.contains("master") || normalizedQuery.contains("lufs") || normalizedQuery.contains("loud") || normalizedQuery.contains("마스터") || normalizedQuery.contains("음압") || normalizedQuery.contains("라우드")),
               let m = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let r = Range(m.range(at: 1), in: normalizedQuery),
               let val = Int(normalizedQuery[r]), val >= 6 && val <= 24 {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-master-lufs-\(val)",
                        prompt: String(localized: "Master this track to -\(val) LUFS with studio EQ & true-peak limiter (.m4a)"),
                        siriHint: String(localized: "\"Master audio to -\(val) LUFS in Studio\"")
                    )
                )
            }
        }

        // Dynamic Color Swatch Count for Adobe .ase (e.g. "6 swatch", "12 colors ase", "팔레트 10")
        if satisfies(.image) && (normalizedQuery.contains("swatch") || normalizedQuery.contains("ase") || normalizedQuery.contains("스와치") || normalizedQuery.contains("팔레트") || normalizedQuery.contains("palette")) {
            if let regex = try? NSRegularExpression(pattern: #"\b(\d{1,2})\b"#),
               let m = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let r = Range(m.range(at: 1), in: normalizedQuery),
               let cnt = Int(normalizedQuery[r]), cnt >= 4 && cnt <= 16 {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-ase-count-\(cnt)",
                        prompt: String(localized: "Extract a \(cnt)-color AI-named Adobe Swatch palette (.ase)"),
                        siriHint: String(localized: "\"Extract \(cnt)-color Adobe Swatch palette in Studio\"")
                    )
                )
            }
        }

        // Platform / Destination Smart Spec Resolver (10-language conversational shortcuts)
        if satisfies(.video) {
            if normalizedQuery.contains("discord") || normalizedQuery.contains("디스코드") || normalizedQuery.contains("kakao") || normalizedQuery.contains("카톡") || normalizedQuery.contains("카카오톡") {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-dest-messenger-10mb",
                        prompt: String(localized: "Compress this video under 10 MB for Discord or messenger sharing"),
                        siriHint: String(localized: "\"Compress video under 10 MB with MyConverter\"")
                    )
                )
            } else if normalizedQuery.contains("reels") || normalizedQuery.contains("릴스") || normalizedQuery.contains("shorts") || normalizedQuery.contains("쇼츠") || normalizedQuery.contains("tiktok") || normalizedQuery.contains("틱톡") {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-dest-vertical-916",
                        prompt: String(localized: "Cut silent pauses, reframe 9:16, and burn subtitles"),
                        siriHint: String(localized: "\"Prepare vertical Shorts video in Studio\"")
                    )
                )
            }
        }

        // Camera RAW Exposure EV Resolver (e.g. "+1.5 EV", "-0.7ev", "raw +1")
        if satisfies(.image) && (attachedFileSignals.hasCameraRAWFile || normalizedQuery.contains("raw") || normalizedQuery.contains("ev") || normalizedQuery.contains("현상") || normalizedQuery.contains("dng")) {
            if let regex = try? NSRegularExpression(pattern: #"([+-]?\d(?:\.\d)?)\s*ev\b|\bev\s*([+-]?\d(?:\.\d)?)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)) {
                let rawStr: String? = {
                    if let r1 = Range(m.range(at: 1), in: normalizedQuery) { return String(normalizedQuery[r1]) }
                    if let r2 = Range(m.range(at: 2), in: normalizedQuery) { return String(normalizedQuery[r2]) }
                    return nil
                }()
                if let rawStr, let evVal = Double(rawStr), evVal >= -3.0 && evVal <= 3.0 {
                    let sign = evVal > 0 ? "+" : ""
                    let evFormatted = "\(sign)\(String(format: "%.1f", evVal)) EV"
                    dynamicItems.append(
                        StudioSuggestionItem(
                            id: "dyn-raw-ev-\(evFormatted)",
                            prompt: String(localized: "Develop Camera RAW photo at \(evFormatted) in Display P3 (.heic)"),
                            siriHint: String(localized: "\"Develop Camera RAW photo in Studio\"")
                        )
                    )
                }
            }
        }

        // Anki Flashcard Deck Count Resolver (e.g. "20 cards", "15장", "25枚", "30张")
        if normalizedQuery.contains("anki") || normalizedQuery.contains("apkg") || normalizedQuery.contains("안키") || normalizedQuery.contains("암기") || normalizedQuery.contains("闪卡") || normalizedQuery.contains("暗記") {
            if let regex = try? NSRegularExpression(pattern: #"\b(\d{1,2})\s*(?:cards?|flashcards?|장|개|枚|张|張|karten|tarjetas|cartes)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let r = Range(m.range(at: 1), in: normalizedQuery),
               let cnt = Int(normalizedQuery[r]), cnt >= 3 && cnt <= 40 {
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-anki-count-\(cnt)",
                        prompt: String(localized: "Build a \(cnt)-card Anki spaced-repetition deck (.apkg)"),
                        siriHint: String(localized: "\"Create Anki flashcard deck in Studio\"")
                    )
                )
            }
        }

        // MusicXML Transpose Semitones Resolver (e.g. "+3 semitones", "-2키", "transpose +4")
        if satisfies(.audioOrMIDI) && (normalizedQuery.contains("musicxml") || normalizedQuery.contains("sheet") || normalizedQuery.contains("transpose") || normalizedQuery.contains("악보") || normalizedQuery.contains("이조") || normalizedQuery.contains("키") || normalizedQuery.contains("楽譜") || normalizedQuery.contains("移調")) {
            if let regex = try? NSRegularExpression(pattern: #"([+-]?\d{1,2})\s*(?:semitones?|steps?|keys?|반음|키|半音)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let r = Range(m.range(at: 1), in: normalizedQuery),
               let semi = Int(normalizedQuery[r]), semi >= -12 && semi <= 12 && semi != 0 {
                let sign = semi > 0 ? "+" : ""
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-mxml-transpose-\(semi)",
                        prompt: String(localized: "Transcribe & transpose MusicXML sheet music by \(sign)\(semi) semitones (.musicxml)"),
                        siriHint: String(localized: "\"Transpose MusicXML score in Studio\"")
                    )
                )
            }
        }

        // Long-Exposure / Chrono-Sequence Frame Count Resolver
        if satisfies(.videoOrBurstImages) && (normalizedQuery.contains("long exposure") || normalizedQuery.contains("light trail") || normalizedQuery.contains("chrono") || normalizedQuery.contains("장노출") || normalizedQuery.contains("궤적") || normalizedQuery.contains("잔상") || normalizedQuery.contains("長時間露光") || normalizedQuery.contains("长曝光")) {
            if let regex = try? NSRegularExpression(pattern: #"\b(\d{1,2})\s*(?:frames?|shots?|프레임|장|枚|帧)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: normalizedQuery, range: NSRange(location: 0, length: (normalizedQuery as NSString).length)),
               let r = Range(m.range(at: 1), in: normalizedQuery),
               let cnt = Int(normalizedQuery[r]), cnt >= 4 && cnt <= 28 {
                let isChrono = normalizedQuery.contains("chrono") || normalizedQuery.contains("잔상") || normalizedQuery.contains("연속")
                let isTrails = normalizedQuery.contains("trail") || normalizedQuery.contains("궤적")
                let promptText = isChrono
                    ? String(localized: "Composite a \(min(cnt, 10))-frame stroboscopic action chrono-sequence (.png)")
                    : (isTrails
                        ? String(localized: "Blend \(cnt) aligned frames into neon light trails (.png)")
                        : String(localized: "Blend \(cnt) aligned frames into a silky ND long-exposure (.png)"))
                dynamicItems.append(
                    StudioSuggestionItem(
                        id: "dyn-longexp-\(cnt)-\(isChrono ? "c" : (isTrails ? "t" : "s"))",
                        prompt: promptText,
                        siriHint: String(localized: "\"Create long-exposure photo in Studio\"")
                    )
                )
            }
        }

        // Apple Wallet Pass Style Resolver
        if normalizedQuery.contains("boarding") || normalizedQuery.contains("탑승권") || normalizedQuery.contains("보딩") || normalizedQuery.contains("搭乗券") || normalizedQuery.contains("登机牌") {
            dynamicItems.append(
                StudioSuggestionItem(
                    id: "dyn-wallet-boarding",
                    prompt: String(localized: "Build an Apple Wallet boarding pass (.pkpass) with barcode"),
                    siriHint: String(localized: "\"Create Apple Wallet pass in Studio\"")
                )
            )
        } else if normalizedQuery.contains("coupon") || normalizedQuery.contains("voucher") || normalizedQuery.contains("쿠폰") || normalizedQuery.contains("クーポン") {
            dynamicItems.append(
                StudioSuggestionItem(
                    id: "dyn-wallet-coupon",
                    prompt: String(localized: "Build an Apple Wallet coupon pass (.pkpass) with barcode"),
                    siriHint: String(localized: "\"Create Apple Wallet pass in Studio\"")
                )
            )
        }

        return dynamicItems
    }

    private static var cachedWordEmbeddings: [NLLanguage: NLEmbedding] = [:]
    private static var cachedSentenceEmbeddings: [NLLanguage: NLEmbedding] = [:]
    private static var cachedCatalogSentenceVectors: [NLLanguage: [String: [Float]]] = [:]
    private static var pendingCatalogVectorLanguages = Set<NLLanguage>()
    private static var attemptedEmbeddingLanguages: Set<NLLanguage> = []
    private static var cachedSemanticNeighbors: [String: Set<String>] = [:]
    private static var cachedSentenceDistances: [String: Double] = [:]
    private static var didStartEmbeddingPrewarm = false

    /// Preloads Apple NaturalLanguage word & sentence embeddings off the main thread
    /// so typing never stalls on model load.
    private static var pendingSemanticNeighborKeys = Set<String>()

    private static func prewarmWordEmbeddingsIfNeeded() {
        guard !didStartEmbeddingPrewarm else { return }
        didStartEmbeddingPrewarm = true
        let langs: [NLLanguage] = Array(Set([.english, activeAppNLLanguage]))
        // Pre-initialize static catalog & IDF index on Studio open so the very first keystroke has zero stutter
        Task(priority: .utility) { @MainActor in
            _ = Self.indexedPromptCatalog.count
            _ = Self.catalogTokenIDFMultiplier.count
        }
        Task.detached(priority: .utility) {
            var loadedWordMap: [NLLanguage: NLEmbedding] = [:]
            var loadedSentenceMap: [NLLanguage: NLEmbedding] = [:]
            for lang in langs {
                if let emb = NLEmbedding.wordEmbedding(for: lang) {
                    loadedWordMap[lang] = emb
                }
                if let sentEmb = NLEmbedding.sentenceEmbedding(for: lang) {
                    loadedSentenceMap[lang] = sentEmb
                }
            }
            await MainActor.run {
                for lang in langs {
                    attemptedEmbeddingLanguages.insert(lang)
                    if let emb = loadedWordMap[lang] {
                        cachedWordEmbeddings[lang] = emb
                    }
                    if let sentEmb = loadedSentenceMap[lang] {
                        cachedSentenceEmbeddings[lang] = sentEmb
                    }
                }
            }
        }
    }

    /// Non-blocking cache lookup for phrase-level `NLEmbedding.sentenceEmbedding`.
    private static func preloadedSentenceEmbedding(for language: NLLanguage) -> NLEmbedding? {
        if !didStartEmbeddingPrewarm {
            prewarmWordEmbeddingsIfNeeded()
        }
        return cachedSentenceEmbeddings[language]
    }

    private static var pendingSentenceQueryKeys = Set<String>()

    /// Computes or retrieves cached phrase-level cosine distances between the user's descriptive typing
    /// and EVERY eligible catalog prompt off the MainActor using pre-normalized NLEmbedding sentence vectors
    /// and Accelerate vDSP SIMD dot products so conversational thoughts across all 150+ workflows match effortlessly.
    private func scheduleSentenceEmbeddingLookupIfNeeded(
        for normalizedQuery: String,
        candidates: [IndexedSearchableSuggestion]
    ) {
        let typingLang = Self.resolvedTypingNLLanguage(for: normalizedQuery)
        let targetLang = Self.preloadedSentenceEmbedding(for: typingLang) != nil ? typingLang : .english
        guard Self.preloadedSentenceEmbedding(for: targetLang) != nil else { return }
        let queryKey = "\(targetLang.rawValue)|\(normalizedQuery)"
        guard !Self.pendingSentenceQueryKeys.contains(queryKey) else { return }

        // Ensure full-catalog L2-normalized vectors are built once per language in the background.
        // Cross-lingual bridge: when the user types in English on a non-English UI, embed the entry's
        // canonical English keyword/hint phrase instead of localized text so cosine similarity works accurately.
        if Self.cachedCatalogSentenceVectors[targetLang] == nil && !Self.pendingCatalogVectorLanguages.contains(targetLang) {
            Self.pendingCatalogVectorLanguages.insert(targetLang)
            let useEnglishCanonical = (targetLang == .english && Self.activeAppNLLanguage != .english)
            let allPairs = Self.indexedPromptCatalog.map { entry -> (id: String, prompt: String) in
                let text = useEnglishCanonical ? entry.englishSemanticPhrase : entry.lowerPrompt
                return (id: entry.item.id, prompt: text)
            }
            Task.detached(priority: .utility) { [weak self] in
                var vecMap: [String: [Float]] = [:]
                vecMap.reserveCapacity(allPairs.count)
                if let emb = NLEmbedding.sentenceEmbedding(for: targetLang) {
                    for pair in allPairs where !pair.prompt.isEmpty {
                        if let rawVec = emb.vector(for: pair.prompt), !rawVec.isEmpty {
                            let fVec = rawVec.map(Float.init)
                            var normSq: Float = 0
                            vDSP_svesq(fVec, 1, &normSq, vDSP_Length(fVec.count))
                            let norm = sqrt(normSq)
                            if norm > 1e-6 {
                                var inv = 1.0 / norm
                                var unit = [Float](repeating: 0, count: fVec.count)
                                vDSP_vsmul(fVec, 1, &inv, &unit, 1, vDSP_Length(fVec.count))
                                vecMap[pair.id] = unit
                            }
                        }
                    }
                }
                let finalMap = vecMap
                await MainActor.run { [weak self] in
                    Self.pendingCatalogVectorLanguages.remove(targetLang)
                    if !finalMap.isEmpty {
                        Self.cachedCatalogSentenceVectors[targetLang] = finalMap
                        self?.cachedMatchingKey = ""
                        self?.sentenceEmbeddingRevision &+= 1
                    }
                }
            }
        }

        let missing = candidates.filter { Self.cachedSentenceDistances["\(queryKey)|\($0.item.id)"] == nil }
        guard !missing.isEmpty else { return }

        Self.pendingSentenceQueryKeys.insert(queryKey)
        let precomputedVecs = Self.cachedCatalogSentenceVectors[targetLang]
        let useEnglishCanonical = (targetLang == .english && Self.activeAppNLLanguage != .english)
        let missingPairs = missing.map { (id: $0.item.id, prompt: useEnglishCanonical ? $0.englishSemanticPhrase : $0.lowerPrompt) }
        Task.detached(priority: .utility) { [weak self] in
            var computed: [String: Double] = [:]
            if let emb = NLEmbedding.sentenceEmbedding(for: targetLang) {
                if let precomputedVecs, !precomputedVecs.isEmpty, let qRaw = emb.vector(for: normalizedQuery), !qRaw.isEmpty {
                    let qFloat = qRaw.map(Float.init)
                    var qNormSq: Float = 0
                    vDSP_svesq(qFloat, 1, &qNormSq, vDSP_Length(qFloat.count))
                    let qNorm = sqrt(qNormSq)
                    if qNorm > 1e-6 {
                        var invQ = 1.0 / qNorm
                        var qUnit = [Float](repeating: 0, count: qFloat.count)
                        vDSP_vsmul(qFloat, 1, &invQ, &qUnit, 1, vDSP_Length(qFloat.count))
                        for pair in missingPairs {
                            if let pUnit = precomputedVecs[pair.id], pUnit.count == qUnit.count {
                                var dot: Float = 0
                                vDSP_dotpr(qUnit, 1, pUnit, 1, &dot, vDSP_Length(qUnit.count))
                                let cosDist = max(0.0, min(2.0, Double(1.0 - dot)))
                                computed["\(queryKey)|\(pair.id)"] = cosDist
                            }
                        }
                    }
                } else {
                    for pair in missingPairs.prefix(64) {
                        let dist = emb.distance(between: normalizedQuery, and: pair.prompt, distanceType: .cosine)
                        if dist.isFinite && dist > 0 && dist < 2.0 {
                            computed["\(queryKey)|\(pair.id)"] = dist
                        }
                    }
                }
            }
            let finalComputed = computed
            await MainActor.run { [weak self] in
                Self.pendingSentenceQueryKeys.remove(queryKey)
                guard !finalComputed.isEmpty else { return }
                if Self.cachedSentenceDistances.count > 2_400 {
                    Self.cachedSentenceDistances.removeAll()
                }
                for (k, v) in finalComputed {
                    Self.cachedSentenceDistances[k] = v
                }
                self?.cachedMatchingKey = ""
                self?.sentenceEmbeddingRevision &+= 1
            }
        }
    }

    private static func cachedSentenceSimilarityBoost(for normalizedQuery: String, entryID: String) -> Int {
        let typingLang = resolvedTypingNLLanguage(for: normalizedQuery)
        let targetLang = cachedSentenceEmbeddings[typingLang] != nil ? typingLang : .english
        let key = "\(targetLang.rawValue)|\(normalizedQuery)|\(entryID)"
        guard let dist = cachedSentenceDistances[key] else { return 0 }
        // Cosine distance in [0, 2]: <= 0.42 is very close conceptual intent, <= 0.62 is meaningfully related
        if dist <= 0.36 { return 16 }
        if dist <= 0.48 { return 11 }
        if dist <= 0.62 { return 6 }
        return 0
    }

    /// Non-blocking cache lookup: returns preloaded embedding immediately, or nil without stalling MainActor.
    private static func preloadedWordEmbedding(for language: NLLanguage) -> NLEmbedding? {
        if !didStartEmbeddingPrewarm {
            prewarmWordEmbeddingsIfNeeded()
        }
        return cachedWordEmbeddings[language]
    }

    /// Strictly non-blocking O(1) semantic neighbor lookup: returns cached neighbors immediately on MainActor
    /// and computes unseen tokens asynchronously off the main thread so keystrokes never stutter.
    private static func semanticNeighbors(for word: String, language: NLLanguage) -> Set<String> {
        guard word.count >= 2 else { return [] }
        let cacheKey = "\(language.rawValue):\(word)"
        if let cached = cachedSemanticNeighbors[cacheKey] { return cached }
        guard preloadedWordEmbedding(for: language) != nil, !pendingSemanticNeighborKeys.contains(cacheKey) else {
            return []
        }
        pendingSemanticNeighborKeys.insert(cacheKey)
        let targetWord = word
        let targetLanguage = language
        Task.detached(priority: .utility) {
            var result = Set<String>()
            if let embedding = NLEmbedding.wordEmbedding(for: targetLanguage) {
                embedding.enumerateNeighbors(for: targetWord, maximumCount: 6, distanceType: .cosine) { neighbor, distance in
                    if distance <= 0.48 {
                        result.insert(neighbor.lowercased())
                    }
                    return true
                }
            }
            let finalResult = result
            await MainActor.run {
                pendingSemanticNeighborKeys.remove(cacheKey)
                if cachedSemanticNeighbors.count > 256 {
                    cachedSemanticNeighbors.removeAll()
                }
                cachedSemanticNeighbors[cacheKey] = finalResult
            }
        }
        return []
    }

    private static var activeAppNLLanguage: NLLanguage {
        let code = (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").lowercased()
        if code.hasPrefix("ko") { return .korean }
        if code.hasPrefix("ja") { return .japanese }
        if code.hasPrefix("zh-hant") || code.hasPrefix("zh-tw") || code.hasPrefix("zh-hk") { return .traditionalChinese }
        if code.hasPrefix("zh") { return .simplifiedChinese }
        if code.hasPrefix("de") { return .german }
        if code.hasPrefix("es") { return .spanish }
        if code.hasPrefix("fr") { return .french }
        if code.hasPrefix("it") { return .italian }
        if code.hasPrefix("pt") { return .portuguese }
        return .english
    }

    /// Uses Apple's NaturalLanguage `NLTokenizer(unit: .word)` so spaceless CJK languages (Japanese, Chinese)
    /// tokenize cleanly alongside Korean and European languages.
    private static func tokenizeWords(in text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = trimmed
        var tokens: [String] = []
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            let word = String(trimmed[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !word.isEmpty { tokens.append(word) }
            return true
        }
        if tokens.isEmpty {
            let seps = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
            return trimmed.components(separatedBy: seps).filter { !$0.isEmpty }
        }
        return tokens
    }

    /// Synthesizes live 2-step chained workflow completions while the user types a first intent
    /// or a multi-step connector ("하고", "해서", "and", "then", "+", etc.).
    private func chainedCompletionSuggestions(for normalizedQuery: String) -> [StudioSuggestionItem] {
        var results: [StudioSuggestionItem] = []
        let hasChainCue = normalizedQuery.contains("하고") || normalizedQuery.contains("해서")
            || normalizedQuery.contains("후") || normalizedQuery.contains("다음")
            || normalizedQuery.contains("그리고") || normalizedQuery.contains(" and")
            || normalizedQuery.contains(" then") || normalizedQuery.contains("+")
            || normalizedQuery.contains(",") || normalizedQuery.contains("して")
            || normalizedQuery.contains("然后") || normalizedQuery.contains("然後")
            || normalizedQuery.contains(" und ") || normalizedQuery.contains(" et ")
            || normalizedQuery.contains(" y ") || normalizedQuery.contains(" e ")

        if satisfies(.image) {
            if normalizedQuery.contains("배경") || normalizedQuery.contains("누끼") || normalizedQuery.contains("background") || normalizedQuery.contains("cutout") {
                results.append(StudioSuggestionItem(
                    id: "chain-img-bg-square",
                    prompt: String(localized: "Remove background and fit on a clean white 1:1 square"),
                    siriHint: String(localized: "\"Prepare product photo in Studio\"")
                ))
                results.append(StudioSuggestionItem(
                    id: "chain-img-bg-sticker",
                    prompt: String(localized: "Remove background and add a white die-cut sticker border"),
                    siriHint: String(localized: "\"Create sticker PNG in Studio\"")
                ))
                if imageCount >= 2 {
                    results.append(StudioSuggestionItem(
                        id: "chain-img-bg-pdf",
                        prompt: String(localized: "Remove backgrounds from all images and combine into a PDF"),
                        siriHint: String(localized: "\"Remove backgrounds and combine into PDF in Studio\"")
                    ))
                }
            } else if normalizedQuery.contains("모자이크") || normalizedQuery.contains("얼굴") || normalizedQuery.contains("개인정보") || normalizedQuery.contains("privacy") || normalizedQuery.contains("face") || normalizedQuery.contains("blur") {
                results.append(StudioSuggestionItem(
                    id: "chain-img-privacy-shield",
                    prompt: String(localized: "Make photo privacy-safe: mosaic faces, redact text, and scrub GPS"),
                    siriHint: String(localized: "\"Make photos privacy-safe with Studio\"")
                ))
                results.append(StudioSuggestionItem(
                    id: "chain-img-privacy-webp",
                    prompt: String(localized: "Mosaic faces, scrub GPS metadata, and optimize to WebP"),
                    siriHint: String(localized: "\"Anonymize and optimize photo in Studio\"")
                ))
            } else if normalizedQuery.contains("스캔") || normalizedQuery.contains("문서") || normalizedQuery.contains("영수증") || normalizedQuery.contains("scan") || normalizedQuery.contains("receipt") {
                results.append(StudioSuggestionItem(
                    id: "chain-img-scan-sum",
                    prompt: String(localized: "Auto-scan perspective, extract text, and summarize"),
                    siriHint: String(localized: "\"Scan and summarize document in Studio\"")
                ))
                results.append(StudioSuggestionItem(
                    id: "chain-img-scan-csv",
                    prompt: String(localized: "Auto-scan document and extract tables into a CSV spreadsheet"),
                    siriHint: String(localized: "\"Extract table to CSV with Studio\"")
                ))
            } else if normalizedQuery.contains("보정") || normalizedQuery.contains("수평") || normalizedQuery.contains("화질") || normalizedQuery.contains("enhance") || normalizedQuery.contains("upscale") {
                results.append(StudioSuggestionItem(
                    id: "chain-img-pro-enhance",
                    prompt: String(localized: "Auto-level horizon and pro-enhance color & clarity"),
                    siriHint: String(localized: "\"Auto-level and enhance photos with Studio\"")
                ))
                results.append(StudioSuggestionItem(
                    id: "chain-img-upscale-webp",
                    prompt: String(localized: "Upscale 2×, denoise, and save as lightweight WebP"),
                    siriHint: String(localized: "\"Upscale and optimize image in Studio\"")
                ))
            }
        }

        if satisfies(.video) {
            if normalizedQuery.contains("자막") || normalizedQuery.contains("subtitle") || normalizedQuery.contains("caption") {
                results.append(StudioSuggestionItem(
                    id: "chain-vid-sub-compress",
                    prompt: String(localized: "Burn subtitles onto the video and compress under 10 MB"),
                    siriHint: String(localized: "\"Burn subtitles and compress video in Studio\"")
                ))
                results.append(StudioSuggestionItem(
                    id: "chain-vid-sub-reframe",
                    prompt: String(localized: "Reframe to 9:16 vertical and burn synchronized subtitles"),
                    siriHint: String(localized: "\"Reframe video and burn subtitles in Studio\"")
                ))
            } else if normalizedQuery.contains("무음") || normalizedQuery.contains("점프컷") || normalizedQuery.contains("압축") || normalizedQuery.contains("compress") || normalizedQuery.contains("silence") || normalizedQuery.contains("reframe") {
                if attachedFileSignals.videoHasAudioTrack {
                    results.append(StudioSuggestionItem(
                        id: "chain-vid-shorts",
                        prompt: String(localized: "Cut silent pauses, reframe 9:16, and burn subtitles"),
                        siriHint: String(localized: "\"Prepare vertical Shorts video in Studio\"")
                    ))
                }
                results.append(StudioSuggestionItem(
                    id: "chain-vid-reframe-compress",
                    prompt: String(localized: "Reframe to 9:16 vertical and compress under 10 MB"),
                    siriHint: String(localized: "\"Reframe and compress video in Studio\"")
                ))
            }
        }

        if satisfies(.pdf) || satisfies(.text) {
            if normalizedQuery.contains("요약") || normalizedQuery.contains("정리") || normalizedQuery.contains("summarize") || normalizedQuery.contains("summary") {
                results.append(StudioSuggestionItem(
                    id: "chain-doc-sum-slides",
                    prompt: String(localized: "Summarize key points into a 5-slide 16:9 presentation deck"),
                    siriHint: String(localized: "\"Create slide deck with Studio\"")
                ))
                results.append(StudioSuggestionItem(
                    id: "chain-doc-sum-flashcards",
                    prompt: String(localized: "Summarize key concepts and create printable Q&A flashcards"),
                    siriHint: String(localized: "\"Create flashcards PDF with Studio\"")
                ))
            } else if normalizedQuery.contains("번역") || normalizedQuery.contains("translate") || normalizedQuery.contains("翻訳") || normalizedQuery.contains("翻译") || normalizedQuery.contains("翻譯") || normalizedQuery.contains("übersetz") || normalizedQuery.contains("tradui") || normalizedQuery.contains("traduc") || normalizedQuery.contains("tradur") || normalizedQuery.contains("traduz") {
                let targetLang = Self.preferredTranslationTargetDisplayName(forDetectedDocLanguage: attachedFileSignals.detectedDocumentLanguage)
                results.append(StudioSuggestionItem(
                    id: "chain-doc-tr-pdf",
                    prompt: String(localized: "Translate naturally into \(targetLang) and save as a clean PDF"),
                    siriHint: String(localized: "\"Translate file with Studio\"")
                ))
            }
        }

        if satisfies(.audio) {
            if normalizedQuery.contains("회의") || normalizedQuery.contains("전사") || normalizedQuery.contains("요약") || normalizedQuery.contains("transcribe") || normalizedQuery.contains("meeting") {
                results.append(StudioSuggestionItem(
                    id: "chain-aud-notes-pdf",
                    prompt: String(localized: "Transcribe speech and export structured meeting notes PDF"),
                    siriHint: String(localized: "\"Create meeting notes with Studio\"")
                ))
                results.append(StudioSuggestionItem(
                    id: "chain-aud-twohost",
                    prompt: String(localized: "Turn this recording into a two-host AI podcast discussion (.m4a)"),
                    siriHint: String(localized: "\"Create two-host AI podcast in Studio\"")
                ))
            } else if normalizedQuery.contains("정리") || normalizedQuery.contains("무음") || normalizedQuery.contains("볼륨") || normalizedQuery.contains("clean") || normalizedQuery.contains("normalize") {
                results.append(StudioSuggestionItem(
                    id: "chain-aud-clean-wf",
                    prompt: String(localized: "Trim silence, normalize loudness, and render a waveform video"),
                    siriHint: String(localized: "\"Clean audio and create waveform video in Studio\"")
                ))
            }
        }

        // Live 10-language trailing-clause completion splitter: when user types "<clause A> <connector> <partial clause B>"
        // (e.g. "배경 제거하고 스와", "raw develop -> lut", "summarize and then anki", "文字起こししてから楽譜"),
        // match the partial trailing clause directly against eligible catalog intents and stitch a fluent sentence.
        let clauseConnectors = [
            " and then ", " -> ", " → ", "->", "→", " then ", " and ",
            "한 다음 ", "한 다음", "하고 ", "하고", "해서 ", " 다음에 ", " 후 ",
            "してから", "して", "然后", "然後", " und dann ", " und ",
            " y luego ", " y ", " puis ", " et ", " e poi ", " e depois "
        ]
        if let hit = clauseConnectors.compactMap({ conn -> (Range<String.Index>, String)? in
            guard let r = normalizedQuery.range(of: conn, options: .backwards) else { return nil }
            return (r, conn)
        }).max(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            let headPart = String(normalizedQuery[..<hit.0.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let tailPart = String(normalizedQuery[hit.0.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if headPart.count >= 2 && !tailPart.isEmpty {
                let headIntent = Self.inferredIntentKey(from: headPart)
                if headIntent != "workflow",
                   let headLabel = Self.localizedClauseLabel(forIntentKey: headIntent) {
                    let tailCompact = Self.foldJapaneseKana(tailPart.replacingOccurrences(of: " ", with: ""))
                    let isTailChosung = Self.isPureHangulChosung(tailCompact)
                    var matchedSecondIntents = Set<String>([headIntent])
                    let eligible = Self.indexedPromptCatalog.filter { satisfies($0.requirement) }
                    for entry in eligible {
                        let candIntent = entry.intentKey
                        guard !matchedSecondIntents.contains(candIntent),
                              let secondLabel = Self.localizedClauseLabel(forIntentKey: candIntent) else { continue }
                        let hitTail: Bool = {
                            if isTailChosung {
                                return entry.keywordChosungs.contains { $0.hasPrefix(tailCompact) }
                                    || entry.promptChosung.contains(tailCompact)
                            }
                            return entry.lowerKeywords.contains { kw in
                                let foldedKW = Self.foldJapaneseKana(kw)
                                return foldedKW.hasPrefix(tailCompact) || Self.matchesHangulPrefix(tailCompact, target: kw)
                            } || entry.promptWords.contains { w in
                                let foldedW = Self.foldJapaneseKana(w)
                                return foldedW.hasPrefix(tailCompact) || Self.matchesHangulPrefix(tailCompact, target: w)
                            }
                        }()
                        if hitTail {
                            matchedSecondIntents.insert(candIntent)
                            let joined = ListFormatter.localizedString(byJoining: [headLabel, secondLabel])
                            let sentence = joined.prefix(1).uppercased() + joined.dropFirst()
                            if !results.contains(where: { $0.prompt.caseInsensitiveCompare(sentence) == .orderedSame }) {
                                results.insert(
                                    StudioSuggestionItem(
                                        id: "chain-tail-\(headIntent)-\(candIntent)",
                                        prompt: sentence,
                                        siriHint: sentence
                                    ),
                                    at: 0
                                )
                                if matchedSecondIntents.count >= 3 { break }
                            }
                        }
                    }
                }
            }
        }

        // Predictive Markov + multilingual clause-continuation synthesis when user types a chaining connector
        // (e.g. "배경 제거하고", "summarize and ", "文字起こしして", "komprimieren und ")
        if hasChainCue {
            let typedIntent = Self.inferredIntentKey(from: normalizedQuery)
            if typedIntent != "workflow",
               let learnedNextIntents = StudioWorkspaceModel.savedIntentTransitions()[typedIntent],
               let topNext = learnedNextIntents.sorted(by: { $0.value > $1.value }).first?.key,
               let firstClause = Self.localizedClauseLabel(forIntentKey: typedIntent),
               let secondClause = Self.localizedClauseLabel(forIntentKey: topNext) {
                let joined = ListFormatter.localizedString(byJoining: [firstClause, secondClause])
                let sentence = joined.prefix(1).uppercased() + joined.dropFirst()
                if !results.contains(where: { $0.prompt.caseInsensitiveCompare(sentence) == .orderedSame }) {
                    results.insert(
                        StudioSuggestionItem(
                            id: "chain-markov-\(typedIntent)-\(topNext)",
                            prompt: sentence,
                            siriHint: sentence
                        ),
                        at: 0
                    )
                }
            }
        }

        return hasChainCue ? results : Array(results.prefix(2))
    }

    /// Maps canonical cross-language intent keys to natural localized action clauses for
    /// real-time predictive multi-step sentence completion across all 10 supported locales.
    private static func localizedClauseLabel(forIntentKey key: String) -> String? {
        switch key {
        case "removeBg": return String(localized: "remove background")
        case "trimMargins": return String(localized: "auto-trim outer margins")
        case "enhance": return String(localized: "auto-level and enhance")
        case "compress": return String(localized: "compress file size")
        case "privacy": return String(localized: "scrub GPS/EXIF metadata")
        case "subtitle": return String(localized: "burn synchronized subtitles")
        case "bilingualSubtitles": return String(localized: "create bilingual dual-language subtitles")
        case "reframe": return String(localized: "reframe to 9:16 vertical")
        case "summarize": return String(localized: "summarize key points")
        case "translate": return String(localized: "translate naturally")
        case "docToMarkdown": return String(localized: "convert into structured Markdown")
        case "slides": return String(localized: "build a presentation slide deck")
        case "twoHostPodcast": return String(localized: "turn into a two-host AI podcast (.m4a)")
        case "spatial3DUSDZ": return String(localized: "build a 3D AR model (.usdz)")
        case "geoRouteGPX": return String(localized: "export a GPS route map (.gpx)")
        case "codeArchitecture": return String(localized: "map into a code architecture blueprint (.html)")
        case "vectorizeSVG": return String(localized: "vectorize into a scalable SVG (.svg)")
        case "publishEPUB": return String(localized: "publish as an Apple Books eBook (.epub)")
        case "extractColorLUT": return String(localized: "extract a 3D film color LUT (.cube)")
        case "applyColorLUT": return String(localized: "apply 3D LUT color grading")
        case "beatVisualizer": return String(localized: "render a beat-synced FFT visualizer video (.mp4)")
        case "kanbanBoard": return String(localized: "build an interactive Kanban action board (.html)")
        case "audioToMIDI": return String(localized: "transcribe melody & chords into editable MIDI (.mid)")
        case "midiToAudio": return String(localized: "render MIDI score into studio piano audio (.m4a)")
        case "separateStems": return String(localized: "separate vocals and karaoke instrumental stems (.m4a)")
        case "spatial3DAudio": return String(localized: "render immersive 3D spatial 8D audio (.m4a)")
        case "depthParallaxVideo": return String(localized: "animate photo into a 2.5D depth-parallax video (.mp4)")
        case "beforeAfterWipe": return String(localized: "create a before & after liquid wipe reveal video (.mp4)")
        case "fontSpecimen": return String(localized: "build an interactive CoreText type specimen (.html)")
        case "researchMatrix": return String(localized: "cross-check documents into a cited research matrix (.html)")
        case "audioToHaptics": return String(localized: "generate a CoreHaptics tactile vibration pattern (.ahap)")
        case "dynamicWallpaper": return String(localized: "build a macOS Light/Dark dynamic wallpaper (.heic)")
        case "bodyPoseHUD": return String(localized: "analyze body pose & joint angles with Vision AI")
        case "lyricVideo": return String(localized: "render a Liquid Glass synced lyric video (.mp4)")
        case "convertLRC": return String(localized: "export synced LRC lyrics (.lrc)")
        case "audioMastering": return String(localized: "master audio to -14 LUFS or apply Lo-Fi mood (.m4a)")
        case "sqliteExplorer": return String(localized: "explore SQLite database as an interactive dashboard (.html)")
        case "colorSwatchASE": return String(localized: "extract an Adobe Swatch color palette (.ase)")
        case "developRAW": return String(localized: "develop Camera RAW in Display P3 (.heic)")
        case "walletPass": return String(localized: "build an interactive Apple Wallet pass (.pkpass)")
        case "musicXML": return String(localized: "transcribe into engraved MusicXML sheet music (.musicxml)")
        case "ankiDeck": return String(localized: "compile an Anki spaced-repetition deck (.apkg)")
        case "longExposure": return String(localized: "blend into a silky ND long-exposure photo (.png)")
        case "unifiedDiff": return String(localized: "generate a POSIX unified diff patch (.diff)")
        case "stringCatalogAudit": return String(localized: "audit .xcstrings localization coverage")
        case "plistStudio": return String(localized: "convert Apple .plist to formatted JSON")
        case "pdf": return String(localized: "combine into a PDF")
        default: return nil
        }
    }

    /// Per-token bidirectional QWERTY <-> Korean Dubeolsik keyboard layout recovery
    /// (e.g. "qorhswp" -> "배경제", "qorh webp" -> "배경 webp", "ㅔㅇㄹ" -> "pdf")
    /// so mixed bilingual queries recover mistyped tokens while preserving valid English/format tokens.
    private static func layoutCorrectedQueryIfNeeded(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }
        let preservedTokens: Set<String> = [
            "pdf", "mp3", "mp4", "m4a", "m4r", "mov", "mkv", "gif", "png", "jpg", "jpeg", "webp", "avif", "heic",
            "wav", "flac", "srt", "vtt", "csv", "json", "zip", "ocr", "qr", "exif", "gps", "4k", "1080", "1080p",
            "720", "720p", "9:16", "16:9", "1:1", "4:5", "4:3", "bg", "wm", "hq", "ig", "yt", "sub", "bw", "pip",
            "lufs", "md", "html", "ai", "hdr", "fps", "mb", "kb",
            "usdz", "gpx", "ar", "3d", "swift", "py", "ts", "js", "sql", "go", "rs", "css",
            "svg", "epub", "cube", "lut", "bpm", "fft", "kanban",
            "midi", "mid", "ttf", "otf", "ttc", "8d", "hrtf", "mr", "stems", "karaoke", "parallax", "font",
            "ahap", "haptic", "lrc", "ase", "gpl", "sqlite", "sqlite3", "db", "lofi", "nightcore", "pose", "heics",
            "raw", "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "ev", "pkpass", "wallet",
            "musicxml", "mxl", "anki", "apkg", "diff", "patch", "plist", "bplist", "xcstrings", "chrono"
        ]
        let parts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        var didChange = false
        var rebuilt: [String] = []
        rebuilt.reserveCapacity(parts.count)

        for part in parts {
            let lower = part.lowercased()
            let isASCII = part.unicodeScalars.allSatisfy { $0.value < 128 }
            if isASCII {
                let isNumericParam = lower.first?.isNumber == true
                if preservedTokens.contains(lower) || isNumericParam || part.count < 2 {
                    rebuilt.append(part)
                    continue
                }
                let converted = StudioKeyboardLayoutConverter.asciiToHangul(part)
                let hasComposedHangul = converted.unicodeScalars.contains { $0.value >= 0xAC00 && $0.value <= 0xD7A3 }
                if hasComposedHangul && converted != part {
                    rebuilt.append(converted)
                    didChange = true
                } else {
                    rebuilt.append(part)
                }
            } else {
                let hasLooseJamo = part.unicodeScalars.contains { $0.value >= 0x3131 && $0.value <= 0x3163 }
                if hasLooseJamo {
                    let converted = StudioKeyboardLayoutConverter.hangulToASCII(part)
                    if !converted.isEmpty && converted != part {
                        rebuilt.append(converted)
                        didChange = true
                        continue
                    }
                }
                rebuilt.append(part)
            }
        }
        guard didChange else { return nil }
        return rebuilt.joined(separator: " ")
    }

    private static let fillerStopWords: Set<String> = [
        "이", "그", "저", "좀", "더", "잘", "빨리", "예쁘게", "깔끔하게", "자연스럽게",
        "해줘", "해주세요", "만들어줘", "바꿔줘", "변경해줘", "부탁해", "줘",
        "파일", "파일을", "사진", "사진을", "영상", "영상을", "동영상", "이미지", "이미지를", "문서", "문서를",
        "the", "this", "that", "these", "please", "make", "turn", "into", "with", "for", "my", "can", "you", "to", "a", "an",
        "の", "を", "に", "で", "と", "は", "が", "この", "それ", "して", "ください",
        "的", "把", "这", "这个", "请", "帮我", "將", "這", "這個", "請",
        "der", "die", "das", "ein", "eine", "bitte", "mit", "für", "und",
        "el", "la", "los", "las", "por", "favor", "con", "para", "este", "esta",
        "le", "les", "un", "une", "des", "avec", "pour", "ce", "cette",
        "il", "lo", "gli", "per", "questo", "questa",
        "o", "os", "as", "um", "uma", "com", "este", "esta"
    ]

    private static let conversationalSynonyms: [String: [String]] = [
        "카톡": ["compress", "privacy", "sticker", "webp"],
        "공유": ["compress", "privacy", "webp", "zip"],
        "share": ["compress", "privacy", "webp", "zip"],
        "유튜브": ["jumpcut", "subtitle", "thumbnail", "highlight", "reframe"],
        "youtube": ["jumpcut", "subtitle", "thumbnail", "highlight", "reframe"],
        "인스타": ["reframe", "crop", "carousel", "collage", "sticker"],
        "social": ["reframe", "crop", "carousel", "collage", "sticker"],
        "보안": ["privacy", "redact", "exif", "lock", "mosaic"],
        "안전": ["privacy", "redact", "exif", "lock", "mosaic"],
        "secure": ["privacy", "redact", "exif", "lock", "mosaic"],
        "화질": ["upscale", "enhance", "sharpen", "denoise"],
        "선명": ["upscale", "enhance", "sharpen", "denoise"],
        "정리": ["rename", "summarize", "zip", "merge", "best"],
        "clean": ["normalize", "silence", "redact", "exif", "rename"],
        "블로그": ["mockup", "webp", "summarize", "watermark"],
        "팟캐스트": ["normalize", "silence", "transcribe", "waveform", "mp3"],
        "podcast": ["normalize", "silence", "transcribe", "waveform", "mp3"],
        "강의": ["transcribe", "summarize", "flashcards", "scenes", "handout"],
        "lecture": ["transcribe", "summarize", "flashcards", "scenes", "handout"],
        "논문": ["summarize", "translate", "searchable", "highlight", "metrics"],
        "paper": ["summarize", "translate", "searchable", "highlight", "metrics"],
        "계약서": ["sign", "lock", "redact", "metrics", "summarize"],
        "contract": ["sign", "lock", "redact", "metrics", "summarize"],
        "영수증": ["scan", "ocr", "table", "csv", "summarize"],
        "receipt": ["scan", "ocr", "table", "csv", "summarize"],
        "인쇄": ["handout", "idphoto", "contact", "planner", "flashcards"],
        "print": ["handout", "idphoto", "contact", "planner", "flashcards"],
        "개발": ["base64", "json", "csv", "icon", "checksum"],
        "dev": ["base64", "json", "csv", "icon", "checksum"],
        "다크": ["dark", "night", "invert"],
        "발표": ["slides", "presentation", "deck", "mockup"],
        "감성": ["film", "polaroid", "vintage", "date", "bokeh"],
        "프로필": ["avatar", "circle", "sticker", "bokeh", "crop"],
        "이중자막": ["bilingual", "subtitle", "srt", "translate"],
        "이중": ["bilingual", "subtitle", "srt", "translate"],
        "마크다운": ["markdown", "document", "structure", "table"],
        "일러스트": ["playground", "illustration", "artwork", "remix"],
        "그림": ["playground", "illustration", "artwork", "sketch"],
        "태그": ["tag", "topic", "keyword", "classify"],
        "분류": ["tag", "topic", "classify", "cluster"],
        "bg": ["background", "remove", "transparent", "blur"],
        "wm": ["watermark", "stamp", "logo"],
        "hq": ["upscale", "enhance", "sharpen", "denoise"],
        "ig": ["instagram", "carousel", "reframe", "4:5", "crop"],
        "yt": ["youtube", "thumbnail", "subtitle", "jumpcut", "highlight"],
        "sub": ["subtitle", "srt", "caption", "burn", "sync"],
        "bw": ["mono", "black", "white", "grayscale"],
        // Multilingual cross-language triggers (JA / ZH / DE / ES / FR / IT / PT)
        "이메일": ["email", "draft", "message", "share", "summarize"],
        "메일": ["email", "draft", "message", "share", "summarize"],
        "초안": ["email", "draft", "message", "share"],
        "스캔": ["scan", "document", "clean", "contrast", "ocr"],
        "비율": ["social", "crop", "pack", "1:1", "4:5", "9:16", "16:9"],
        "email": ["email", "draft", "message", "share", "summarize"],
        "draft": ["email", "draft", "message", "share"],
        "sns": ["social", "crop", "pack", "reframe", "carousel"],
        "背景": ["background", "remove", "transparent", "blur"],
        "削除": ["remove", "background", "silence", "exif"],
        "切り抜き": ["remove", "background", "crop", "trim"],
        "圧縮": ["compress", "shrink", "small", "webp"],
        "压缩": ["compress", "shrink", "small", "webp"],
        "壓縮": ["compress", "shrink", "small", "webp"],
        "要約": ["summarize", "summary", "brief", "email", "notes", "slides"],
        "总结": ["summarize", "summary", "brief", "email", "notes", "slides"],
        "摘要": ["summarize", "summary", "brief", "email", "notes", "slides"],
        "翻訳": ["translate", "bilingual", "subtitle", "language"],
        "翻译": ["translate", "bilingual", "subtitle", "language"],
        "翻譯": ["translate", "bilingual", "subtitle", "language"],
        "メール": ["email", "draft", "message", "share"],
        "邮件": ["email", "draft", "message", "share"],
        "郵件": ["email", "draft", "message", "share"],
        "スキャン": ["scan", "clean", "document", "ocr"],
        "扫描": ["scan", "clean", "document", "ocr"],
        "掃描": ["scan", "clean", "document", "ocr"],
        "zusammenfassen": ["summarize", "summary", "brief", "email"],
        "übersetzen": ["translate", "bilingual", "subtitle"],
        "komprimieren": ["compress", "shrink", "webp"],
        "hintergrund": ["background", "remove", "blur"],
        "resumir": ["summarize", "summary", "brief", "email"],
        "traducir": ["translate", "bilingual", "subtitle"],
        "comprimir": ["compress", "shrink", "webp"],
        "fondo": ["background", "remove", "blur"],
        "résumer": ["summarize", "summary", "brief", "email"],
        "traduire": ["translate", "bilingual", "subtitle"],
        "compresser": ["compress", "shrink", "webp"],
        "arrière-plan": ["background", "remove", "blur"],
        "riassumi": ["summarize", "summary", "brief", "email"],
        "traduci": ["translate", "bilingual", "subtitle"],
        "sfondo": ["background", "remove", "blur"],
        "resumo": ["summarize", "summary", "brief", "email"],
        "traduzir": ["translate", "bilingual", "subtitle"],
        "fundo": ["background", "remove", "blur"],
        "字幕": ["subtitle", "srt", "caption", "burn"],
        "總結": ["summarize", "summary", "notes", "slides"],
        "音声": ["audio", "voice", "clarity", "transcribe", "mp3"],
        "音频": ["audio", "voice", "clarity", "transcribe", "mp3"],
        "音訊": ["audio", "voice", "clarity", "transcribe", "mp3"],
        "余白": ["margin", "trim", "crop", "border"],
        "留白": ["margin", "trim", "crop", "border"],
        "モザイク": ["mosaic", "face", "privacy", "blur"],
        "马赛克": ["mosaic", "face", "privacy", "blur"],
        "馬賽克": ["mosaic", "face", "privacy", "blur"],
        "結合": ["merge", "combine", "pdf"],
        "合并": ["merge", "combine", "pdf"],
        "合併": ["merge", "combine", "pdf"],
        "変換": ["convert", "mp4", "webp", "mp3"],
        "转换": ["convert", "mp4", "webp", "mp3"],
        "轉換": ["convert", "mp4", "webp", "mp3"],
        "高画質": ["upscale", "enhance", "denoise", "quality"],
        "高清": ["upscale", "enhance", "denoise", "quality"],
        "文字起こし": ["transcribe", "meeting", "notes", "srt"],
        "転写": ["transcribe", "meeting", "notes"],
        "komprim": ["compress", "shrink", "small"],
        "entfern": ["remove", "background", "silence", "trim"],
        "untertitel": ["subtitle", "srt", "burn"],
        "zusammenfass": ["summarize", "summary", "notes"],
        "übersetz": ["translate", "language"],
        "transkrib": ["transcribe", "meeting", "notes"],
        "comprim": ["compress", "shrink", "small"],
        "eliminar": ["remove", "background", "silence", "trim"],
        "subtítul": ["subtitle", "srt", "burn"],
        "resum": ["summarize", "summary", "notes"],
        "traduc": ["translate", "language"],
        "supprim": ["remove", "background", "silence", "trim"],
        "sous-titr": ["subtitle", "srt", "burn"],
        "résum": ["summarize", "summary", "notes"],
        "tradui": ["translate", "language"],
        "rimuov": ["remove", "background", "silence", "trim"],
        "sottotitol": ["subtitle", "srt", "burn"],
        "riassum": ["summarize", "summary", "notes"],
        "tradur": ["translate", "language"],
        "remov": ["remove", "background", "silence", "trim"],
        "legenda": ["subtitle", "srt", "burn"],
        "traduz": ["translate", "language"],
        "캘린더": ["calendar", "ics", "event", "invite"],
        "일정": ["calendar", "ics", "event", "schedule"],
        "보케": ["bokeh", "depth", "portrait", "blur"],
        "아웃포커싱": ["bokeh", "depth", "portrait", "blur"],
        "퀴즈": ["quiz", "study", "flashcard", "html"],
        "플래시카드": ["flashcard", "study", "quiz", "html"],
        "썸네일팩": ["thumbnail", "pack", "video", "hero"],
        "カレンダー": ["calendar", "ics", "event"],
        "ボケ": ["bokeh", "depth", "portrait"],
        "クイズ": ["quiz", "study", "flashcard"],
        "日历": ["calendar", "ics", "event"],
        "虚化": ["bokeh", "depth", "portrait"],
        "测验": ["quiz", "study", "flashcard"],
        "calend": ["calendar", "ics", "event"],
        "kalender": ["calendar", "ics", "event"],
        "bokeh": ["bokeh", "depth", "portrait", "blur"],
        "quiz": ["quiz", "study", "flashcard", "html"],
        "지출": ["expense", "ledger", "receipt", "csv", "invoice"],
        "경비": ["expense", "ledger", "receipt", "csv", "invoice"],
        "가계부": ["expense", "ledger", "receipt", "csv"],
        "오디오그램": ["audiogram", "quote", "waveform", "video", "mp4"],
        "대시보드": ["dashboard", "data", "chart", "html", "interactive"],
        "経費": ["expense", "ledger", "receipt", "csv"],
        "支出": ["expense", "ledger", "receipt", "csv"],
        "报销": ["expense", "ledger", "receipt", "csv"],
        "報銷": ["expense", "ledger", "receipt", "csv"],
        "オーディオグラム": ["audiogram", "quote", "waveform", "video"],
        "ダッシュボード": ["dashboard", "data", "chart", "html"],
        "仪表盘": ["dashboard", "data", "chart", "html"],
        "儀表板": ["dashboard", "data", "chart", "html"],
        "ausgaben": ["expense", "ledger", "receipt", "csv"],
        "gastos": ["expense", "ledger", "receipt", "csv"],
        "dépenses": ["expense", "ledger", "receipt", "csv"],
        "spese": ["expense", "ledger", "receipt", "csv"],
        "despesas": ["expense", "ledger", "receipt", "csv"],
        "audiogram": ["audiogram", "quote", "waveform", "video", "mp4"],
        "dashboard": ["dashboard", "data", "chart", "html", "interactive"],
        "여행": ["travel", "journal", "map", "gps", "photo", "html"],
        "지도": ["travel", "journal", "map", "gps", "photo"],
        "브랜드": ["brand", "color", "palette", "style", "wcag", "token"],
        "컬러시스템": ["brand", "color", "palette", "style", "wcag", "token"],
        "쇼노트": ["shownotes", "podcast", "chapters", "transcript", "quotes"],
        "旅行": ["travel", "journal", "map", "gps", "photo"],
        "カラーシステム": ["brand", "color", "palette", "style", "wcag"],
        "ショーノート": ["shownotes", "podcast", "chapters", "transcript"],
        "配色": ["brand", "color", "palette", "style", "wcag"],
        "shownotes": ["shownotes", "podcast", "chapters", "transcript", "quotes"],
        "journal": ["travel", "journal", "map", "gps", "photo", "html"],
        "wcag": ["brand", "color", "palette", "style", "wcag", "token"],
        "공간": ["spatial", "3d", "parallax", "depth", "card"],
        "입체": ["spatial", "3d", "parallax", "depth", "card"],
        "시차": ["spatial", "3d", "parallax", "depth", "card"],
        "spatial": ["spatial", "3d", "parallax", "depth", "card"],
        "parallax": ["spatial", "3d", "parallax", "depth", "card"],
        "지식": ["knowledge", "graph", "concept", "map", "mindmap"],
        "개념도": ["knowledge", "graph", "concept", "map", "mindmap"],
        "graph": ["knowledge", "graph", "concept", "map", "mindmap"],
        "오디오브리핑": ["audio", "briefing", "spoken", "podcast", "listen"],
        "음성브리핑": ["audio", "briefing", "spoken", "podcast", "listen"],
        "듣기": ["audio", "briefing", "spoken", "voiceover", "podcast"],
        "listen": ["audio", "briefing", "spoken", "voiceover", "podcast"],
        "空間": ["spatial", "3d", "parallax", "depth", "card"],
        "視差": ["spatial", "3d", "parallax", "depth", "card"],
        "视差": ["spatial", "3d", "parallax", "depth", "card"],
        "ナレッジ": ["knowledge", "graph", "concept", "map"],
        "知识图谱": ["knowledge", "graph", "concept", "map"],
        "知識圖譜": ["knowledge", "graph", "concept", "map"],
        "ブリーフィング": ["audio", "briefing", "spoken", "podcast"],
        "简报": ["audio", "briefing", "spoken", "podcast"],
        "簡報": ["audio", "briefing", "spoken", "podcast"],
        "usdz": ["usdz", "3d", "ar", "spatial", "model"],
        "ar": ["usdz", "3d", "ar", "spatial", "model"],
        "입체모델": ["usdz", "3d", "ar", "spatial", "model"],
        "3d모델": ["usdz", "3d", "ar", "spatial", "model"],
        "모델": ["usdz", "3d", "ar", "spatial", "model"],
        "두명": ["two-host", "podcast", "dialogue", "conversation", "m4a"],
        "대화": ["two-host", "podcast", "dialogue", "conversation", "m4a"],
        "대담": ["two-host", "podcast", "dialogue", "conversation", "m4a"],
        "notebooklm": ["two-host", "podcast", "dialogue", "briefing", "m4a"],
        "対談": ["two-host", "podcast", "dialogue", "conversation", "m4a"],
        "双人": ["two-host", "podcast", "dialogue", "conversation", "m4a"],
        "雙人": ["two-host", "podcast", "dialogue", "conversation", "m4a"],
        "gpx": ["gpx", "gps", "route", "map", "travel"],
        "경로": ["gpx", "gps", "route", "map", "travel"],
        "동선": ["gpx", "gps", "route", "map", "travel"],
        "ルート": ["gpx", "gps", "route", "map", "travel"],
        "路线": ["gpx", "gps", "route", "map", "travel"],
        "路線": ["gpx", "gps", "route", "map", "travel"],
        "코드": ["code", "architecture", "blueprint", "diagram", "symbols", "midi", "chords"],
        "구조도": ["code", "architecture", "blueprint", "diagram", "symbols"],
        "아키텍처": ["code", "architecture", "blueprint", "diagram", "symbols"],
        "의존성": ["code", "architecture", "blueprint", "diagram", "symbols"],
        "コード": ["code", "architecture", "blueprint", "diagram", "symbols"],
        "アーキテクチャ": ["code", "architecture", "blueprint", "diagram", "symbols"],
        "代码": ["code", "architecture", "blueprint", "diagram", "symbols"],
        "程式碼": ["code", "architecture", "blueprint", "diagram", "symbols"],
        "asshuku": ["compress", "mb", "mp4", "pdf"],
        "haikei": ["background", "remove", "transparent", "png"],
        "jimaku": ["subtitle", "srt", "bilingual", "caption"],
        "youyaku": ["summarize", "briefing", "podcast"],
        "honyaku": ["translate", "bilingual"],
        "architektur": ["code", "architecture", "blueprint", "diagram", "symbols"],
        "route": ["gpx", "gps", "map", "travel"],
        "ruta": ["gpx", "gps", "map", "travel"],
        "itinéraire": ["gpx", "gps", "map", "travel"],
        "percorso": ["gpx", "gps", "map", "travel"],
        "modèle": ["usdz", "3d", "ar", "spatial"],
        "modello": ["usdz", "3d", "ar", "spatial"],
        "riassumere": ["summarize", "briefing", "podcast"],
        "tradurre": ["translate", "bilingual"],
        "svg": ["svg", "vector", "vectorize", "scalable", "bezier", "logo", "illustration"],
        "벡터": ["svg", "vector", "vectorize", "scalable", "bezier", "logo"],
        "벡터화": ["svg", "vector", "vectorize", "scalable", "bezier"],
        "베지어": ["svg", "vector", "vectorize", "scalable"],
        "ベクター": ["svg", "vector", "vectorize", "scalable"],
        "矢量": ["svg", "vector", "vectorize", "scalable"],
        "向量": ["svg", "vector", "vectorize", "scalable"],
        "vektor": ["svg", "vector", "vectorize", "scalable"],
        "vector": ["svg", "vector", "vectorize", "scalable", "bezier"],
        "vectorizar": ["svg", "vector", "vectorize", "scalable"],
        "vectoriser": ["svg", "vector", "vectorize", "scalable"],
        "vettoriale": ["svg", "vector", "vectorize", "scalable"],
        "epub": ["epub", "ebook", "books", "apple books", "publish", "book"],
        "전자책": ["epub", "ebook", "books", "apple books", "publish", "book"],
        "이북": ["epub", "ebook", "books", "apple books", "publish"],
        "출판": ["epub", "ebook", "books", "apple books", "publish"],
        "電子書籍": ["epub", "ebook", "books", "apple books", "publish"],
        "电子书": ["epub", "ebook", "books", "apple books", "publish"],
        "電子書": ["epub", "ebook", "books", "apple books", "publish"],
        "ebook": ["epub", "ebook", "books", "apple books", "publish"],
        "lut": ["lut", "cube", "color", "grade", "film", "cinema", "davinci", "final cut"],
        "cube": ["lut", "cube", "color", "grade", "film", "cinema"],
        "색감": ["lut", "cube", "color", "grade", "film", "cinema", "palette"],
        "색보정": ["lut", "cube", "color", "grade", "film", "enhance"],
        "컬러그레이딩": ["lut", "cube", "color", "grade", "film", "cinema"],
        "필름색감": ["lut", "cube", "color", "grade", "film", "vintage"],
        "カラーグレーディング": ["lut", "cube", "color", "grade", "film"],
        "调色": ["lut", "cube", "color", "grade", "film"],
        "調色": ["lut", "cube", "color", "grade", "film"],
        "farblook": ["lut", "cube", "color", "grade", "film"],
        "etalonnage": ["lut", "cube", "color", "grade", "film"],
        "gradazione": ["lut", "cube", "color", "grade", "film"],
        "bpm": ["bpm", "beat", "visualizer", "spectrum", "fft", "music", "mp4"],
        "비트": ["bpm", "beat", "visualizer", "spectrum", "fft", "music"],
        "비주얼라이저": ["bpm", "beat", "visualizer", "spectrum", "fft", "waveform"],
        "스펙트럼영상": ["bpm", "beat", "visualizer", "spectrum", "fft", "mp4"],
        "ビジュアライザー": ["bpm", "beat", "visualizer", "spectrum", "fft"],
        "可视化": ["bpm", "beat", "visualizer", "spectrum", "fft"],
        "視覺化": ["bpm", "beat", "visualizer", "spectrum", "fft"],
        "칸반": ["kanban", "sprint", "board", "action", "tasks", "todo", "html"],
        "액션보드": ["kanban", "sprint", "board", "action", "tasks", "todo"],
        "스프린트": ["kanban", "sprint", "board", "action", "tasks"],
        "업무보드": ["kanban", "sprint", "board", "action", "tasks"],
        "カンバン": ["kanban", "sprint", "board", "action", "tasks"],
        "看板": ["kanban", "sprint", "board", "action", "tasks"],
        "kanban": ["kanban", "sprint", "board", "action", "tasks", "todo", "html"],
        // Quantum 10-language synonyms + Japanese Romaji & Chinese Pinyin phonetics
        "midi": ["midi", "mid", "melody", "chords", "piano", "score", "garageband", "logic"],
        "미디": ["midi", "mid", "melody", "chords", "piano", "score"],
        "악보": ["midi", "mid", "musicxml", "sheet", "melody", "chords", "piano", "score", "staff", "notes", "transpose"],
        "멜로디": ["midi", "mid", "melody", "chords", "piano"],
        "코드진행": ["midi", "mid", "chords", "melody", "harmony"],
        "楽譜": ["midi", "mid", "musicxml", "sheet", "melody", "chords", "piano", "score", "staff", "notes"],
        "扒谱": ["midi", "mid", "melody", "chords", "piano", "score"],
        "樂譜": ["midi", "mid", "melody", "chords", "piano", "score"],
        "partitura": ["midi", "mid", "melody", "chords", "score"],
        "partition": ["midi", "mid", "melody", "chords", "score"],
        "noten": ["midi", "mid", "melody", "chords", "score"],
        "karaoke": ["karaoke", "stems", "vocals", "instrumental", "separate", "mr", "acapella"],
        "반주": ["karaoke", "stems", "vocals", "instrumental", "separate", "mr"],
        "mr": ["karaoke", "stems", "vocals", "instrumental", "separate"],
        "보컬": ["vocals", "stems", "karaoke", "instrumental", "separate", "acapella"],
        "보컬분리": ["vocals", "stems", "karaoke", "instrumental", "separate"],
        "보컬제거": ["vocals", "stems", "karaoke", "instrumental", "separate"],
        "아카펠라": ["vocals", "stems", "acapella", "separate"],
        "カラオケ": ["karaoke", "stems", "vocals", "instrumental", "separate"],
        "伴奏": ["karaoke", "stems", "vocals", "instrumental", "separate"],
        "人声": ["vocals", "stems", "karaoke", "instrumental", "separate"],
        "人聲": ["vocals", "stems", "karaoke", "instrumental", "separate"],
        "stems": ["stems", "vocals", "instrumental", "karaoke", "separate"],
        "8d": ["8d", "spatial", "binaural", "hrtf", "3d", "concert", "audio"],
        "공간음향": ["8d", "spatial", "binaural", "hrtf", "3d", "audio"],
        "입체음향": ["8d", "spatial", "binaural", "hrtf", "3d", "audio"],
        "立体音響": ["8d", "spatial", "binaural", "hrtf", "3d", "audio"],
        "空间音频": ["8d", "spatial", "binaural", "hrtf", "3d", "audio"],
        "空間音訊": ["8d", "spatial", "binaural", "hrtf", "3d", "audio"],
        "binaural": ["8d", "spatial", "binaural", "hrtf", "3d", "audio"],
        "움직이는사진": ["parallax", "2.5d", "depth", "motion", "video", "mp4"],
        "입체영상": ["parallax", "2.5d", "depth", "motion", "video", "mp4"],
        "패럴랙스": ["parallax", "2.5d", "depth", "motion", "video", "mp4"],
        "와이프": ["wipe", "before", "after", "reveal", "comparison", "video"],
        "폰트": ["font", "typeface", "specimen", "glyph", "ttf", "otf", "css"],
        "서체": ["font", "typeface", "specimen", "glyph", "ttf", "otf", "css"],
        "글꼴": ["font", "typeface", "specimen", "glyph", "ttf", "otf", "css"],
        "フォント": ["font", "typeface", "specimen", "glyph", "ttf", "otf"],
        "字体": ["font", "typeface", "specimen", "glyph", "ttf", "otf"],
        "字體": ["font", "typeface", "specimen", "glyph", "ttf", "otf"],
        "schrift": ["font", "typeface", "specimen", "glyph", "ttf", "otf"],
        "police": ["font", "typeface", "specimen", "glyph", "ttf", "otf"],
        "fuente": ["font", "typeface", "specimen", "glyph", "ttf", "otf"],
        "교차검증": ["research", "matrix", "citation", "conflict", "compare", "synthesis"],
        "교차분석": ["research", "matrix", "citation", "conflict", "compare", "synthesis"],
        "모순": ["research", "matrix", "citation", "conflict", "compare"],
        "交叉验证": ["research", "matrix", "citation", "conflict", "compare"],
        "交叉驗證": ["research", "matrix", "citation", "conflict", "compare"],
        // Japanese Romaji & Chinese Pinyin natural typing bridges
        "gakufu": ["midi", "mid", "musicxml", "sheet", "melody", "chords", "score", "notes"],
        "kukan": ["8d", "spatial", "binaural", "3d", "audio"],
        "fonto": ["font", "typeface", "specimen", "glyph"],
        "hikaku": ["compare", "research", "matrix", "diff"],
        "rittai": ["parallax", "3d", "usdz", "spatial"],
        "beijing": ["background", "remove", "transparent", "png"],
        "yasuo": ["compress", "mb", "mp4", "pdf"],
        "fanyi": ["translate", "bilingual"],
        "zimu": ["subtitle", "srt", "caption"],
        "banzou": ["karaoke", "stems", "vocals", "instrumental"],
        "ziti": ["font", "typeface", "specimen", "glyph"],
        "duibi": ["compare", "research", "matrix", "before", "after"],
        // Prism 10-language synonyms + Romaji/Pinyin bridges
        "햅틱": ["haptic", "ahap", "tactile", "vibration", "beat"],
        "진동": ["haptic", "ahap", "tactile", "vibration", "beat"],
        "haptic": ["haptic", "ahap", "tactile", "vibration", "corehaptics"],
        "ahap": ["haptic", "ahap", "tactile", "vibration", "corehaptics"],
        "触覚": ["haptic", "ahap", "tactile", "vibration"],
        "触感": ["haptic", "ahap", "tactile", "vibration"],
        "觸感": ["haptic", "ahap", "tactile", "vibration"],
        "배경화면": ["wallpaper", "dynamic", "heic", "light", "dark", "desktop"],
        "다이나믹": ["wallpaper", "dynamic", "heic", "light", "dark"],
        "다이내믹": ["wallpaper", "dynamic", "heic", "light", "dark"],
        "壁紙": ["wallpaper", "dynamic", "heic", "light", "dark"],
        "壁纸": ["wallpaper", "dynamic", "heic", "light", "dark"],
        "桌布": ["wallpaper", "dynamic", "heic", "light", "dark"],
        "자세": ["pose", "biomechanics", "skeleton", "joint", "angle", "workout", "vision"],
        "스켈레톤": ["pose", "biomechanics", "skeleton", "joint", "angle"],
        "관절": ["pose", "biomechanics", "skeleton", "joint", "angle"],
        "폼체크": ["pose", "biomechanics", "skeleton", "joint", "angle", "workout"],
        "姿勢": ["pose", "biomechanics", "skeleton", "joint", "angle"],
        "姿态": ["pose", "biomechanics", "skeleton", "joint", "angle"],
        "가사": ["lyric", "lrc", "karaoke", "video", "synced", "subtitle"],
        "리릭": ["lyric", "lrc", "video", "synced", "kinetic"],
        "歌詞": ["lyric", "lrc", "video", "synced"],
        "歌词": ["lyric", "lrc", "video", "synced"],
        "로파이": ["lofi", "lo-fi", "vinyl", "chill", "master", "reverb"],
        "lofi": ["lofi", "lo-fi", "vinyl", "chill", "slowed", "audio"],
        "슬로우": ["slowed", "reverb", "dreamy", "lofi", "pitch"],
        "나이트코어": ["nightcore", "speed", "pitch", "fast", "audio"],
        "마스터링": ["master", "lufs", "eq", "limiter", "broadcast", "audio"],
        "マスタリング": ["master", "lufs", "eq", "limiter", "audio"],
        "母带": ["master", "lufs", "eq", "limiter", "audio"],
        "sqlite": ["sqlite", "db", "database", "sql", "schema", "table", "csv", "json"],
        "데이터베이스": ["sqlite", "db", "database", "sql", "schema", "table"],
        "스키마": ["sqlite", "db", "database", "sql", "schema", "table"],
        "스와치": ["swatch", "ase", "palette", "color", "adobe", "hex"],
        "スウォッチ": ["swatch", "ase", "palette", "color", "adobe"],
        "色板": ["swatch", "ase", "palette", "color", "adobe"],
        "shindou": ["haptic", "ahap", "tactile", "vibration"],
        "kabegami": ["wallpaper", "dynamic", "heic", "light", "dark"],
        "kashi": ["lyric", "lrc", "video", "synced"],
        "shisei": ["pose", "biomechanics", "skeleton", "joint"],
        "geci": ["lyric", "lrc", "video", "synced"],
        "bizhi": ["wallpaper", "dynamic", "heic", "light", "dark"],
        "shujuku": ["sqlite", "db", "database", "schema", "table"],
        "현상": ["raw", "dng", "develop", "ciraw", "p3", "hdr", "exposure", "filmic"],
        "로우": ["raw", "dng", "cr3", "nef", "arw", "develop", "camera"],
        "dng": ["raw", "dng", "develop", "ciraw", "heic", "hdr"],
        "現像": ["raw", "dng", "develop", "ciraw", "p3", "hdr"],
        "ウォレット": ["wallet", "pkpass", "ticket", "pass", "boarding"],
        "うぉれっと": ["wallet", "pkpass", "ticket", "pass", "boarding"],
        "월렛": ["wallet", "pkpass", "ticket", "boarding", "pass", "coupon"],
        "탑승권": ["boarding", "wallet", "pkpass", "flight", "ticket", "pass"],
        "보딩패스": ["boarding", "wallet", "pkpass", "flight", "ticket", "pass"],
        "티켓": ["ticket", "wallet", "pkpass", "event", "barcode", "pass"],
        "쿠폰": ["coupon", "wallet", "pkpass", "voucher", "discount"],
        "pkpass": ["pkpass", "wallet", "ticket", "boarding", "coupon", "pass"],
        "搭乗券": ["boarding", "wallet", "pkpass", "flight", "ticket"],
        "登机牌": ["boarding", "wallet", "pkpass", "flight", "ticket"],
        "오선지": ["musicxml", "sheet", "score", "staff", "notes"],
        "이조": ["transpose", "musicxml", "key", "semitone", "sheet"],
        "乐谱": ["musicxml", "sheet", "score", "staff", "midi", "notes"],
        "안키": ["anki", "apkg", "flashcard", "deck", "study", "memorize", "srs"],
        "암기": ["anki", "apkg", "flashcard", "deck", "study", "quiz"],
        "단어장": ["anki", "apkg", "flashcard", "vocab", "csv", "study"],
        "apkg": ["anki", "apkg", "flashcard", "deck", "study"],
        "暗記": ["anki", "apkg", "flashcard", "deck", "study"],
        "闪卡": ["anki", "apkg", "flashcard", "deck", "study"],
        "장노출": ["long", "exposure", "nd", "silky", "trails", "stack", "motion"],
        "궤적": ["trail", "trails", "light", "neon", "star", "long", "exposure"],
        "잔상": ["chrono", "stroboscopic", "action", "ghost", "sequence", "motion"],
        "연속동작": ["chrono", "stroboscopic", "action", "sequence", "motion"],
        "長時間露光": ["long", "exposure", "silky", "nd", "trails"],
        "长曝光": ["long", "exposure", "silky", "nd", "trails"],
        "패치": ["diff", "patch", "unified", "git", "compare"],
        "디프": ["diff", "patch", "unified", "git", "compare"],
        "plist": ["plist", "property", "bplist", "xml", "json", "apple", "config"],
        "xcstrings": ["xcstrings", "localization", "catalog", "missing", "translate", "l10n", "xcode"],
        "로컬라이징": ["xcstrings", "localization", "catalog", "missing", "translate", "l10n"],
        "genzou": ["raw", "dng", "develop", "camera"],
        "anki": ["anki", "apkg", "flashcard", "deck", "study"],
        "yuepu": ["musicxml", "sheet", "score", "notes"],
        "shanka": ["anki", "apkg", "flashcard", "deck", "study"],
        "changbaoguang": ["long", "exposure", "silky", "trails"],
        "excel": ["xlsx", "excel", "spreadsheet", "workbook", "sheet", "table", "csv"],
        "xlsx": ["xlsx", "excel", "spreadsheet", "workbook", "sheet", "csv", "json"],
        "spreadsheet": ["xlsx", "excel", "csv", "sheet", "table", "workbook"],
        "엑셀": ["xlsx", "excel", "spreadsheet", "workbook", "sheet", "csv"],
        "스프레드시트": ["xlsx", "excel", "spreadsheet", "csv", "sheet"],
        "エクセル": ["xlsx", "excel", "spreadsheet", "workbook"],
        "表格": ["xlsx", "excel", "spreadsheet", "csv", "table"],
        "word": ["docx", "word", "document", "pages", "markdown", "pdf"],
        "docx": ["docx", "word", "document", "pages", "markdown", "pdf"],
        "워드": ["docx", "word", "document", "pdf", "markdown"],
        "ワード": ["docx", "word", "document", "pdf"],
        "vault": ["myvault", "vault", "aes", "encrypt", "decrypt", "unlock", "password", "lock"],
        "myvault": ["myvault", "vault", "aes", "encrypt", "decrypt", "unlock"],
        "encrypt": ["vault", "myvault", "aes", "encrypt", "lock", "password", "secure"],
        "decrypt": ["vault", "myvault", "decrypt", "unlock", "aes", "open"],
        "unlock": ["vault", "myvault", "decrypt", "unlock", "pdf", "password"],
        "암호화": ["vault", "myvault", "aes", "encrypt", "lock", "password"],
        "복호화": ["vault", "myvault", "decrypt", "unlock", "aes"],
        "잠금": ["vault", "myvault", "encrypt", "lock", "password"],
        "볼트": ["vault", "myvault", "aes", "encrypt", "decrypt"],
        "暗号化": ["vault", "myvault", "aes", "encrypt", "lock"],
        "復号": ["vault", "myvault", "decrypt", "unlock"],
        "加密": ["vault", "myvault", "aes", "encrypt", "lock"],
        "解密": ["vault", "myvault", "decrypt", "unlock"],
        "ssl": ["cert", "certificate", "x509", "tls", "pem", "der", "expiry", "san"],
        "tls": ["cert", "certificate", "x509", "ssl", "pem", "der"],
        "cert": ["cert", "certificate", "x509", "ssl", "tls", "pem", "der"],
        "certificate": ["cert", "certificate", "x509", "ssl", "tls", "pem", "der"],
        "x509": ["cert", "certificate", "x509", "ssl", "tls", "pem", "der"],
        "pem": ["pem", "der", "cer", "crt", "cert", "x509", "ssl", "tls"],
        "인증서": ["cert", "certificate", "x509", "ssl", "tls", "pem", "der"],
        "証明書": ["cert", "certificate", "x509", "ssl", "tls", "pem", "der"],
        "证书": ["cert", "certificate", "x509", "ssl", "tls", "pem", "der"],
        "證書": ["cert", "certificate", "x509", "ssl", "tls", "pem", "der"],
        "jupyter": ["ipynb", "jupyter", "notebook", "python", "eda", "pandas", "script"],
        "ipynb": ["ipynb", "jupyter", "notebook", "python", "py", "pdf", "markdown"],
        "notebook": ["ipynb", "jupyter", "notebook", "python", "eda"],
        "주피터": ["ipynb", "jupyter", "notebook", "python", "eda"],
        "노트북": ["ipynb", "jupyter", "notebook", "python"],
        "eml": ["eml", "email", "mail", "mime", "attachment", "spf", "dkim", "reply"],
        "spectrogram": ["spectrogram", "fft", "cutoff", "lossless", "flac", "frequency", "forensic"],
        "cutoff": ["spectrogram", "fft", "cutoff", "lossless", "flac", "transcode"],
        "스펙트로그램": ["spectrogram", "fft", "cutoff", "lossless", "frequency", "forensic"],
        "スペクトログラム": ["spectrogram", "fft", "cutoff", "lossless", "frequency"],
        "频谱图": ["spectrogram", "fft", "cutoff", "lossless", "frequency"],
        "頻譜圖": ["spectrogram", "fft", "cutoff", "lossless", "frequency"],
        "comic": ["cbz", "comic", "manga", "archive", "reader", "pages", "spread"],
        "manga": ["cbz", "manga", "comic", "rtl", "reader", "pages"],
        "cbz": ["cbz", "comic", "manga", "archive", "pages"],
        "만화": ["cbz", "comic", "manga", "rtl", "pages"],
        "코믹": ["cbz", "comic", "manga", "archive"],
        "漫画": ["cbz", "comic", "manga", "rtl"],
        "mermaid": ["mermaid", "mmd", "flowchart", "sequence", "state", "diagram", "architecture"],
        "flowchart": ["mermaid", "mmd", "flowchart", "diagram", "workflow"],
        "sequence": ["mermaid", "mmd", "sequence", "diagram"],
        "diagram": ["mermaid", "mmd", "flowchart", "sequence", "mindmap", "architecture"],
        "머메이드": ["mermaid", "mmd", "flowchart", "sequence", "diagram"],
        "플로우차트": ["mermaid", "mmd", "flowchart", "diagram"],
        "순서도": ["mermaid", "mmd", "flowchart", "diagram"],
        "フローチャート": ["mermaid", "mmd", "flowchart", "diagram"],
        "流程图": ["mermaid", "mmd", "flowchart", "diagram"],
        "流程圖": ["mermaid", "mmd", "flowchart", "diagram"],
        "yaml": ["yaml", "yml", "toml", "json", "config", "convert"],
        "yml": ["yaml", "yml", "toml", "json", "config"],
        "toml": ["toml", "yaml", "yml", "json", "config"],
        "seal": ["seal", "invisible", "watermark", "steganography", "provenance", "copyright", "verify"],
        "steganography": ["seal", "invisible", "watermark", "lsb", "provenance"],
        "invisible": ["seal", "invisible", "watermark", "provenance", "copyright"],
        "비가시": ["seal", "invisible", "watermark", "provenance", "copyright"],
        "워터마크": ["watermark", "seal", "invisible", "logo", "proof"],
        "pet": ["sticker", "portrait", "bokeh", "background", "animal"],
        "shoumeisho": ["cert", "certificate", "x509", "ssl", "tls", "pem"],
        "angouka": ["vault", "myvault", "aes", "encrypt", "lock"],
        "jiami": ["vault", "myvault", "aes", "encrypt", "lock"],
        "liuchengtu": ["mermaid", "mmd", "flowchart", "diagram"]
    ]

    /// Lightweight Simplified -> Traditional / canonical CJK character fold map for high-frequency Studio terms.
    private static let cjkVariantFoldMap: [Character: Character] = [
        "證": "证", "書": "书", "圖": "图", "頻": "频", "譜": "谱", "壓": "压", "縮": "缩",
        "轉": "转", "換": "换", "譯": "译", "視": "视", "音": "音", "檔": "档", "記": "记",
        "筆": "笔", "畫": "画", "漫": "漫", "鎖": "锁", "鑰": "钥", "隱": "隐", "網": "网",
        "頁": "页", "編": "编", "輯": "辑", "檢": "检", "驗": "验", "無": "无", "損": "损",
        "聲": "声", "軌": "轨", "詞": "词", "樂": "乐", "動": "动", "態": "态", "連": "连"
    ]

    /// Cross-script query folder: Japanese Katakana->Hiragana, Chinese Trad->Simp, and European diacritic stripping.
    private static func foldMultilingualToken(_ text: String) -> String {
        if text.allSatisfy(\.isASCII) { return text }
        var folded = foldJapaneseKana(text)
        if folded.contains(where: { cjkVariantFoldMap[$0] != nil }) {
            folded = String(folded.map { cjkVariantFoldMap[$0] ?? $0 })
        }
        if folded.unicodeScalars.contains(where: { $0.value >= 0x00C0 && $0.value <= 0x024F }) {
            folded = folded.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        }
        return folded
    }

    /// Parses 10-language directional conversion queries (e.g. "csv -> xlsx", "pdf to docx", "json을 yaml로",
    /// "ipynbからpy", "eml转pdf", "pem en der") against attached media signals without suggesting redundant self-conversions.
    private func directionalConversionSuggestion(for q: String) -> StudioSuggestionItem? {
        let pattern = #"(?:([a-z0-9]{2,9})\s*(?:->|=>|→|\bto\b|\binto\b|\bzu\b|\bin\b|\ben\b|\bpara\b|\ba\b|에서|을|를|から|转|轉)\s*\.?([a-z0-9]{2,9}))|(?:\.?([a-z0-9]{2,9})\s*(?:으로|로|へ|に|に변환|に変換|に保存))"#
        guard let rx = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = rx.firstMatch(in: q, range: NSRange(location: 0, length: (q as NSString).length)) else {
            return nil
        }
        let targetRaw: String? = {
            if m.range(at: 2).location != NSNotFound, let r = Range(m.range(at: 2), in: q) { return String(q[r]).lowercased() }
            if m.range(at: 3).location != NSNotFound, let r = Range(m.range(at: 3), in: q) { return String(q[r]).lowercased() }
            return nil
        }()
        guard let target = targetRaw else { return nil }
        let soleExt = attachedURLs.count == 1 ? attachedURLs[0].pathExtension.lowercased() : nil
        if let soleExt, soleExt == target { return nil }

        switch target {
        case "xlsx", "excel":
            guard satisfies(.excelOrTabular) else { return nil }
            return StudioSuggestionItem(id: "dir-to-xlsx", prompt: String(localized: "Convert this dataset into a styled Excel workbook (.xlsx)"), siriHint: String(localized: "\"Build Excel XLSX workbook in Studio\""))
        case "docx", "word":
            guard satisfies(.wordOrDocument) else { return nil }
            return StudioSuggestionItem(id: "dir-to-docx", prompt: String(localized: "Convert this document into an editable styled Word file (.docx)"), siriHint: String(localized: "\"Convert to Word DOCX in Studio\""))
        case "yaml", "yml":
            guard satisfies(.configFile) else { return nil }
            return StudioSuggestionItem(id: "dir-to-yaml", prompt: String(localized: "Convert this configuration cleanly to YAML (.yaml)"), siriHint: String(localized: "\"Convert config to YAML in Studio\""))
        case "toml":
            guard satisfies(.configFile) else { return nil }
            return StudioSuggestionItem(id: "dir-to-toml", prompt: String(localized: "Convert this configuration cleanly to TOML (.toml)"), siriHint: String(localized: "\"Convert config to TOML in Studio\""))
        case "json":
            if attachedFileSignals.hasExcelXLSXFile {
                return StudioSuggestionItem(id: "dir-xlsx-json", prompt: String(localized: "Convert all Excel sheets into structured JSON"), siriHint: String(localized: "\"Convert Excel XLSX to JSON in Studio\""))
            }
            if attachedFileSignals.hasStructuredConfigFile {
                return StudioSuggestionItem(id: "dir-cfg-json", prompt: String(localized: "Convert this configuration cleanly to formatted JSON"), siriHint: String(localized: "\"Convert config to JSON in Studio\""))
            }
            if attachedFileSignals.hasPlistFile {
                return StudioSuggestionItem(id: "dir-plist-json", prompt: String(localized: "Convert this Apple .plist property list to formatted JSON"), siriHint: String(localized: "\"Convert plist to JSON in Studio\""))
            }
            return nil
        case "csv":
            if attachedFileSignals.hasExcelXLSXFile {
                return StudioSuggestionItem(id: "dir-xlsx-csv", prompt: String(localized: "Export the primary Excel sheet cleanly to CSV"), siriHint: String(localized: "\"Convert Excel XLSX to CSV in Studio\""))
            }
            if attachedFileSignals.hasSQLiteFile {
                return StudioSuggestionItem(id: "dir-db-csv", prompt: String(localized: "Export the main SQLite table to a clean CSV spreadsheet"), siriHint: String(localized: "\"Export SQLite table to CSV in Studio\""))
            }
            return nil
        case "py", "python":
            guard attachedFileSignals.hasJupyterNotebookFile else { return nil }
            return StudioSuggestionItem(id: "dir-ipynb-py", prompt: String(localized: "Extract code cells from this Jupyter notebook into a clean .py script"), siriHint: String(localized: "\"Export Jupyter notebook to Python script\""))
        case "ipynb":
            guard satisfies(.notebookOrTabular) else { return nil }
            return StudioSuggestionItem(id: "dir-csv-ipynb", prompt: String(localized: "Generate a Python 3 EDA Jupyter notebook (.ipynb) for this dataset"), siriHint: String(localized: "\"Create Jupyter EDA notebook in Studio\""))
        case "der", "cer":
            guard attachedFileSignals.hasCertificateFile else { return nil }
            return StudioSuggestionItem(id: "dir-cert-der", prompt: String(localized: "Convert this X.509 certificate to binary DER format (.der)"), siriHint: String(localized: "\"Convert certificate to DER in Studio\""))
        case "pem":
            guard attachedFileSignals.hasCertificateFile else { return nil }
            return StudioSuggestionItem(id: "dir-cert-pem", prompt: String(localized: "Convert this X.509 certificate to Base64 PEM format (.pem)"), siriHint: String(localized: "\"Convert certificate to PEM in Studio\""))
        case "cbz":
            guard satisfies(.comicOrVisualPages) else { return nil }
            return StudioSuggestionItem(id: "dir-to-cbz", prompt: String(localized: "Repackage pages into a swipeable .cbz comic book archive"), siriHint: String(localized: "\"Publish CBZ comic archive in Studio\""))
        case "mmd", "mermaid":
            return StudioSuggestionItem(id: "dir-to-mmd", prompt: String(localized: "Visualize this content as an interactive Mermaid diagram (.mmd)"), siriHint: String(localized: "\"Generate Mermaid diagram in Studio\""))
        case "myvault", "vault":
            guard satisfies(.anyAttachedFile) else { return nil }
            return StudioSuggestionItem(id: "dir-to-vault", prompt: String(localized: "Encrypt attached file(s) inside a zero-knowledge AES-256 vault (.myvault)"), siriHint: String(localized: "\"Encrypt file in AES-256 vault\""))
        case "md", "markdown":
            if attachedFileSignals.hasWordDOCXFile {
                return StudioSuggestionItem(id: "dir-docx-md", prompt: String(localized: "Convert this Word document (.docx) to clean Markdown"), siriHint: String(localized: "\"Convert Word DOCX to Markdown in Studio\""))
            }
            if attachedFileSignals.hasJupyterNotebookFile {
                return StudioSuggestionItem(id: "dir-ipynb-md", prompt: String(localized: "Export this Jupyter notebook (.ipynb) to Markdown (.md)"), siriHint: String(localized: "\"Export Jupyter notebook to Markdown\""))
            }
            return nil
        case "pdf":
            if attachedFileSignals.hasWordDOCXFile {
                return StudioSuggestionItem(id: "dir-docx-pdf", prompt: String(localized: "Render this Word document (.docx) into an archival PDF"), siriHint: String(localized: "\"Convert Word DOCX to PDF in Studio\""))
            }
            if attachedFileSignals.hasEmailEMLFile {
                return StudioSuggestionItem(id: "dir-eml-pdf", prompt: String(localized: "Archive this email (.eml) as a printable A4 PDF"), siriHint: String(localized: "\"Archive email as PDF in Studio\""))
            }
            if attachedFileSignals.hasJupyterNotebookFile {
                return StudioSuggestionItem(id: "dir-ipynb-pdf", prompt: String(localized: "Publish this Jupyter notebook (.ipynb) as a clean PDF report"), siriHint: String(localized: "\"Export Jupyter notebook to PDF\""))
            }
            return nil
        default:
            return nil
        }
    }

    /// Folds Japanese Katakana into Hiragana so typing either script matches both seamlessly
    /// (zero allocation fast-path when input has no Katakana scalars U+30A1...U+30F6).
    private static func foldJapaneseKana(_ text: String) -> String {
        let hasKatakana = text.unicodeScalars.contains { $0.value >= 0x30A1 && $0.value <= 0x30F6 }
        guard hasKatakana else { return text }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        for s in text.unicodeScalars {
            if s.value >= 0x30A1 && s.value <= 0x30F6, let mapped = UnicodeScalar(s.value - 0x60) {
                out.append(mapped)
            } else {
                out.append(s)
            }
        }
        return String(out)
    }

    private struct IndexedSearchableSuggestion {
        let item: StudioSuggestionItem
        let lowerPrompt: String
        let englishSemanticPhrase: String
        let promptWords: [String]
        let promptWordSet: Set<String>
        let promptChosung: String
        let compactPrompt: String
        let lowerKeywords: [String]
        let lowerKeywordSet: Set<String>
        let keywordChosungs: [String]
        let foldedAccentTokens: [String]
        let intentKey: String
        let requirement: StudioCatalogMediaRequirement
        let category: StudioSuggestionCategory
    }

    /// Pre-tokenized & pre-indexed catalog computed once to avoid hundreds of NLTokenizer, ICU folding & Chosung allocations per keystroke.
    private static let indexedPromptCatalog: [IndexedSearchableSuggestion] = searchablePromptCatalog.map { entry in
        let lowerPrompt = entry.prompt.lowercased()
        let promptWords = tokenizeWords(in: lowerPrompt)
        let lowerKeywords = entry.keywords.map { $0.lowercased() }
        var foldedAccents: [String] = []
        for tok in lowerKeywords + promptWords where !tok.allSatisfy(\.isASCII) {
            let folded = tok.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if folded != tok && folded.allSatisfy(\.isASCII) {
                foldedAccents.append(folded)
            }
        }
        let asciiKeywordPhrase = lowerKeywords.filter { $0.allSatisfy(\.isASCII) && $0.count >= 2 }.prefix(14).joined(separator: " ")
        let englishSemanticPhrase = asciiKeywordPhrase.isEmpty ? lowerPrompt : asciiKeywordPhrase
        return IndexedSearchableSuggestion(
            item: StudioSuggestionItem(id: entry.id, prompt: entry.prompt, siriHint: entry.siriHint),
            lowerPrompt: lowerPrompt,
            englishSemanticPhrase: englishSemanticPhrase,
            promptWords: promptWords,
            promptWordSet: Set(promptWords),
            promptChosung: hangulChosung(of: lowerPrompt),
            compactPrompt: lowerPrompt.replacingOccurrences(of: " ", with: ""),
            lowerKeywords: lowerKeywords,
            lowerKeywordSet: Set(lowerKeywords),
            keywordChosungs: lowerKeywords.map { hangulChosung(of: $0) },
            foldedAccentTokens: foldedAccents,
            intentKey: inferredIntentKey(from: lowerPrompt),
            requirement: entry.requirement,
            category: entry.category
        )
    }

    /// Precomputed BM25-style inverse document frequency (IDF) multiplier per catalog token:
    /// rare domain tokens (e.g. "lufs", "bilingual", "markdown", "playground", "bokeh") carry up to
    /// 2.0x weight over ubiquitous verbs ("convert", "make", "변환") for sharper multi-word ranking.
    private static let catalogTokenIDFMultiplier: [String: Double] = {
        let totalDocs = Double(max(indexedPromptCatalog.count, 1))
        var docFreq: [String: Int] = [:]
        for entry in indexedPromptCatalog {
            let uniqueTokens = entry.lowerKeywordSet.union(entry.promptWordSet)
            for tok in uniqueTokens {
                docFreq[tok, default: 0] += 1
            }
        }
        var weights: [String: Double] = [:]
        weights.reserveCapacity(docFreq.count)
        for (tok, df) in docFreq {
            // Smooth BM25 IDF scaled cleanly into [0.85, 1.95]
            let idf = log((totalDocs + 1.0) / (Double(df) + 1.0)) + 1.0
            weights[tok] = min(1.95, max(0.85, idf * 0.42))
        }
        return weights
    }()

    private static func tokenIDFMultiplier(for token: String, lemma: String) -> Double {
        if let w = catalogTokenIDFMultiplier[token] { return w }
        if lemma != token, let w = catalogTokenIDFMultiplier[lemma] { return w }
        return 1.25
    }

    private func matchingSuggestions(for rawQuery: String) -> [StudioSuggestionItem] {
        let baseQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !baseQuery.isEmpty else {
            previousPromptQuery = ""
            didBacktrackQuery = false
            return []
        }

        // Track significant backspacing so stale AI prefix completions clear instantly when rethinking intent
        if previousPromptQuery != baseQuery {
            didBacktrackQuery = previousPromptQuery.count >= baseQuery.count + 3 && previousPromptQuery.hasPrefix(baseQuery)
            previousPromptQuery = baseQuery
        }

        // Memoize per-frame & per-query so repeated SwiftUI reads in the same render pass are O(1)
        let cacheKey = "\(baseQuery)|\(attachedURLs.count)|\(latestResult?.id.uuidString ?? "")|\(liveTypingQueryKey)|\(aiLiveTypingSuggestions.count)|\(pinnedPrompts.count)|\(suggestionRotationSeed)|\(sentenceEmbeddingRevision)"
        if cacheKey == cachedMatchingKey {
            return cachedMatchingResults
        }

        var results = matchingSuggestionsCore(for: baseQuery)
        if results.isEmpty,
           let corrected = Self.layoutCorrectedQueryIfNeeded(rawQuery) {
            let correctedLower = corrected.lowercased()
            if correctedLower != baseQuery {
                results = matchingSuggestionsCore(for: correctedLower)
            }
        }
        cachedMatchingKey = cacheKey
        cachedMatchingResults = results
        return results
    }

    private func matchingSuggestionsCore(for normalizedQuery: String) -> [StudioSuggestionItem] {
        let rawTokens = Self.tokenizeWords(in: normalizedQuery)
        guard !rawTokens.isEmpty else { return [] }

        let filteredTokens = rawTokens.filter { !Self.fillerStopWords.contains($0) }
        let effectiveTokens = filteredTokens.isEmpty ? rawTokens : filteredTokens

        let normalizedEffectiveTokens = effectiveTokens.map { Self.normalizedKoreanStem($0) }
        let compactQuery = normalizedQuery.replacingOccurrences(of: " ", with: "")
        let lemmaTokens = Self.lemmatizeTokens(normalizedEffectiveTokens.joined(separator: " "))

        let appLang = Self.activeAppNLLanguage
        let pairedTokens: [(raw: String, lemma: String, synonyms: [String], semanticSet: Set<String>)] = normalizedEffectiveTokens.enumerated().map { idx, tok in
            let lem = idx < lemmaTokens.count ? lemmaTokens[idx] : tok
            let syns = Self.conversationalSynonyms[tok]
                ?? Self.conversationalSynonyms[lem]
                ?? Self.conversationalSynonyms.first(where: { tok.hasPrefix($0.key) })?.value
                ?? []
            let probeWord = lem.count >= 2 ? lem : tok
            var semSet = Set<String>()
            if tok.count >= 2 {
                if tok.allSatisfy(\.isASCII), tok.count >= 3 {
                    semSet.formUnion(Self.semanticNeighbors(for: probeWord, language: .english))
                } else {
                    semSet.formUnion(Self.semanticNeighbors(for: probeWord, language: appLang))
                }
            }
            return (tok, lem, syns, semSet)
        }

        var scored: [(item: StudioSuggestionItem, category: StudioSuggestionCategory, score: Int)] = []
        var seenPrompts = Set<String>()

        // -1. Live on-device Apple Intelligence completions (exact cache hit or smooth prefix retention while fresh results load)
        let activeAICompletions: [StudioSuggestionItem] = {
            if let cached = aiLiveTypingCache[normalizedQuery], !cached.isEmpty {
                return cached
            }
            if liveTypingQueryKey == normalizedQuery && !aiLiveTypingSuggestions.isEmpty {
                return aiLiveTypingSuggestions
            }
            if !didBacktrackQuery,
               !liveTypingQueryKey.isEmpty,
               normalizedQuery.hasPrefix(liveTypingQueryKey),
               !aiLiveTypingSuggestions.isEmpty {
                return aiLiveTypingSuggestions
            }
            return []
        }()
        if !activeAICompletions.isEmpty {
            let isExactAI = (liveTypingQueryKey == normalizedQuery) || (aiLiveTypingCache[normalizedQuery] != nil)
            let baseAIScore = isExactAI ? 48 : 34
            for (idx, item) in activeAICompletions.prefix(2).enumerated() {
                let key = item.prompt.lowercased()
                if key != normalizedQuery, seenPrompts.insert(key).inserted {
                    scored.append((item, idx == 0 ? .intelligence : .workflow, baseAIScore - idx * 3))
                }
            }
        }

        // -0.5. Post-Result Contextual Follow-Up Boost: immediately surface matching follow-ups while typing
        if let recentResult = latestResult {
            let followUps = contextualFollowUpPrompts(for: recentResult)
            for (idx, fu) in followUps.enumerated() {
                let lowerFU = fu.lowercased()
                let matchesFollowUp = effectiveTokens.contains { tok in
                    lowerFU.contains(tok)
                } || pairedTokens.contains { pair in
                    pair.synonyms.contains { lowerFU.contains($0) }
                }
                if matchesFollowUp, lowerFU != normalizedQuery, seenPrompts.insert(lowerFU).inserted {
                    let item = StudioSuggestionItem(
                        id: "live-followup-\(idx)",
                        prompt: fu,
                        siriHint: String(localized: "\"Chain follow-up in Studio\"")
                    )
                    scored.append((item, .workflow, 44 - idx * 2))
                }
            }
        }

        // 0. Live parameterized & use-case dynamic suggestions (exact MB, speed, duration, resolution, aspect ratio, language, format)
        for item in dynamicParameterizedSuggestions(for: normalizedQuery) {
            let key = item.prompt.lowercased()
            if key != normalizedQuery, seenPrompts.insert(key).inserted {
                scored.append((item, .conversion, 40))
            }
        }

        // 0a. Composable multi-intent live workflow synthesizer (combines 2+ intents detected in partial typing)
        if let composed = synthesizeMultiStepQuerySuggestion(for: normalizedQuery) {
            let key = composed.prompt.lowercased()
            if key != normalizedQuery, seenPrompts.insert(key).inserted {
                scored.append((composed, .workflow, 46))
            }
        }

        // 0b. Live multi-step chained workflow completions
        for (idx, item) in chainedCompletionSuggestions(for: normalizedQuery).enumerated() {
            let key = item.prompt.lowercased()
            if key != normalizedQuery, seenPrompts.insert(key).inserted {
                scored.append((item, .workflow, 38 - idx * 2))
            }
        }

        func scoreToken(
            _ token: String,
            lemma: String,
            semanticSet: Set<String>,
            against lowerKeywords: [String],
            lowerKeywordSet: Set<String>,
            keywordChosungs: [String],
            foldedAccentTokens: [String],
            promptWords: [String],
            promptWordSet: Set<String>,
            promptChosung: String,
            lowerPrompt: String
        ) -> Int {
            let isSingleASCII = token.count == 1 && token.allSatisfy(\.isASCII)
            let isChosung = Self.isPureHangulChosung(token)
            var best = 0

            if isChosung {
                if keywordChosungs.contains(where: { $0.hasPrefix(token) }) {
                    best = max(best, 10)
                } else if keywordChosungs.contains(where: { $0.contains(token) }) {
                    best = max(best, 7)
                } else if promptChosung.contains(token) {
                    best = max(best, 6)
                }
                return best
            }

            let candidates = (lemma != token) ? [token, lemma] : [token]
            for cand in candidates {
                if isSingleASCII {
                    if lowerKeywords.contains(where: { $0.hasPrefix(cand) }) { best = max(best, 6) }
                    if promptWords.contains(where: { $0.hasPrefix(cand) }) { best = max(best, 5) }
                } else {
                    if lowerKeywordSet.contains(cand) || promptWordSet.contains(cand) {
                        best = max(best, 14)
                    } else if lowerKeywords.contains(where: { $0.hasPrefix(cand) }) || promptWords.contains(where: { $0.hasPrefix(cand) }) {
                        best = max(best, 10)
                    } else if !cand.allSatisfy(\.isASCII), cand.count >= 2,
                              lowerKeywords.contains(where: { kw in
                                  guard kw.count >= 2 else { return false }
                                  if !kw.allSatisfy(\.isASCII), cand.hasPrefix(kw) || Self.matchesHangulPrefix(cand, target: kw) { return true }
                                  let fCand = Self.foldMultilingualToken(cand)
                                  let fKW = Self.foldMultilingualToken(kw)
                                  return fKW == fCand || fKW.hasPrefix(fCand)
                              }) {
                        best = max(best, 10)
                    } else if !cand.allSatisfy(\.isASCII), promptWords.contains(where: {
                        Self.matchesHangulPrefix(cand, target: $0) || Self.foldMultilingualToken($0).hasPrefix(Self.foldMultilingualToken(cand))
                    }) {
                        best = max(best, 9)
                    } else if lowerKeywords.contains(where: { $0.contains(cand) }) {
                        best = max(best, 6)
                    } else if lowerPrompt.contains(cand) {
                        best = max(best, 6)
                    } else if cand.count >= 3 && cand.allSatisfy(\.isASCII) {
                        if lowerKeywords.contains(where: { kw in
                            guard kw.count >= 3 && kw.allSatisfy(\.isASCII) else { return false }
                            if Self.isWithinEditDistanceOneOrTransposition(cand, kw) { return true }
                            // Prefix edit-distance-1 for incomplete mistyped words (e.g. "exel" -> "excel", "jupytr" -> "jupyter")
                            if cand.count >= 4 && kw.count > cand.count {
                                return Self.isWithinEditDistanceOneOrTransposition(cand, String(kw.prefix(cand.count)))
                                    || Self.isWithinEditDistanceOneOrTransposition(cand, String(kw.prefix(cand.count + 1)))
                            }
                            return false
                        }) {
                            best = max(best, 7)
                        } else if cand.count >= 4, promptWords.contains(where: { $0.count >= 4 && $0.allSatisfy(\.isASCII) && Self.isWithinEditDistanceOneOrTransposition(cand, $0) }) {
                            best = max(best, 6)
                        } else if !foldedAccentTokens.isEmpty && cand.count >= 3 {
                            // Pre-folded diacritic-insensitive match (zero per-keystroke ICU string allocation)
                            if foldedAccentTokens.contains(where: { $0 == cand || $0.hasPrefix(cand) }) {
                                best = max(best, 9)
                            }
                        }
                    } else if !cand.allSatisfy(\.isASCII), cand.count >= 2 {
                        if lowerKeywords.contains(where: { !$0.allSatisfy(\.isASCII) && Self.isWithinHangulJamoDistanceOne(cand, $0) }) {
                            best = max(best, 8)
                        } else if promptWords.contains(where: { !$0.allSatisfy(\.isASCII) && Self.isWithinHangulJamoDistanceOne(cand, $0) }) {
                            best = max(best, 7)
                        }
                    }
                }
            }

            // O(1) semantic neighbor lookup using preloaded NLEmbedding (no per-template ML calls)
            if best == 0 && !semanticSet.isEmpty {
                if !semanticSet.isDisjoint(with: lowerKeywordSet) || !semanticSet.isDisjoint(with: promptWordSet) {
                    best = 7
                }
            }
            return best
        }

        func evaluateIndexed(
            item: StudioSuggestionItem,
            lowerPrompt: String,
            promptWords: [String],
            promptWordSet: Set<String>,
            promptChosung: String,
            compactPrompt: String,
            lowerKeywords: [String],
            lowerKeywordSet: Set<String>,
            keywordChosungs: [String],
            foldedAccentTokens: [String],
            category: StudioSuggestionCategory,
            contextBoost: Int
        ) {
            guard lowerPrompt != normalizedQuery else { return }
            guard !seenPrompts.contains(lowerPrompt) else { return }

            var totalScore = 0
            var matchedTokens = 0
            for pair in pairedTokens {
                var s = scoreToken(
                    pair.raw,
                    lemma: pair.lemma,
                    semanticSet: pair.semanticSet,
                    against: lowerKeywords,
                    lowerKeywordSet: lowerKeywordSet,
                    keywordChosungs: keywordChosungs,
                    foldedAccentTokens: foldedAccentTokens,
                    promptWords: promptWords,
                    promptWordSet: promptWordSet,
                    promptChosung: promptChosung,
                    lowerPrompt: lowerPrompt
                )
                if s == 0 && !pair.synonyms.isEmpty {
                    if pair.synonyms.contains(where: { syn in lowerKeywordSet.contains(syn) || promptWordSet.contains(syn) }) {
                        s = 9
                    }
                }
                if s > 0 {
                    let idfFactor = Self.tokenIDFMultiplier(for: pair.raw, lemma: pair.lemma)
                    totalScore += Int((Double(s) * idfFactor).rounded())
                    matchedTokens += 1
                }
            }

            // Compound Korean / spaceless match fallback (e.g. "배경제거", "음성추출", "얼굴모자이크", "다크모드")
            var compactMatched = false
            if compactQuery.count >= 3 {
                if compactPrompt.contains(compactQuery) {
                    totalScore += 12
                    compactMatched = true
                } else {
                    let hitKeywords = lowerKeywords.filter { kw in kw.count >= 2 && compactQuery.contains(kw) }
                    if hitKeywords.count >= 2 {
                        totalScore += hitKeywords.count * 9
                        compactMatched = true
                    }
                }
            }

            // Require all tokens to match for 1-2 word queries; allow 1 unmatched filler word for 3+ word queries
            let requiredMatches = pairedTokens.count <= 2 ? pairedTokens.count : max(2, pairedTokens.count - 1)
            guard matchedTokens >= requiredMatches || compactMatched else { return }

            // Prefix & sequential phrase-coherence bonus when the prompt opens with or preserves typed token order
            var coherenceBoost = 0
            if lowerPrompt.hasPrefix(normalizedQuery) {
                coherenceBoost += 6
            } else if pairedTokens.count >= 2 {
                var cursor = lowerPrompt.startIndex
                var inOrderHits = 0
                for pair in pairedTokens {
                    if let range = lowerPrompt[cursor..<lowerPrompt.endIndex].range(of: pair.raw) {
                        inOrderHits += 1
                        cursor = range.upperBound
                    }
                }
                if inOrderHits == pairedTokens.count {
                    coherenceBoost += 4
                }
            }

            let signalBoost = signalRelevanceBoost(for: item.id, keywords: lowerKeywords, category: category)
            seenPrompts.insert(lowerPrompt)
            scored.append((item, category, totalScore + contextBoost + signalBoost + coherenceBoost))
        }

        func evaluateDynamic(item: StudioSuggestionItem, keywords: [String], category: StudioSuggestionCategory, contextBoost: Int) {
            let lowerPrompt = item.prompt.lowercased()
            guard lowerPrompt != normalizedQuery, !seenPrompts.contains(lowerPrompt) else { return }
            let promptWords = Self.tokenizeWords(in: lowerPrompt)
            let lowerKeywords = keywords.map { $0.lowercased() }
            evaluateIndexed(
                item: item,
                lowerPrompt: lowerPrompt,
                promptWords: promptWords,
                promptWordSet: Set(promptWords),
                promptChosung: Self.hangulChosung(of: lowerPrompt),
                compactPrompt: lowerPrompt.replacingOccurrences(of: " ", with: ""),
                lowerKeywords: lowerKeywords,
                lowerKeywordSet: Set(lowerKeywords),
                keywordChosungs: lowerKeywords.map { Self.hangulChosung(of: $0) },
                foldedAccentTokens: [],
                category: category,
                contextBoost: contextBoost
            )
        }

        // 1. Check current file-aware initial & follow-up suggestions
        for item in initialSuggestions {
            evaluateDynamic(item: item, keywords: [], category: .intelligence, contextBoost: 4)
        }

        // 2. Check pinned user recipes
        for saved in pinnedPrompts {
            let item = StudioSuggestionItem(id: "pin-\(saved.hashValue)", prompt: saved, siriHint: saved)
            evaluateDynamic(item: item, keywords: ["recipe", "saved", "레시피"], category: .workflow, contextBoost: 5)
        }

        // 3. Check pre-indexed bilingual capability catalog filtered to attached/output media types
        let markovNextLower: Set<String> = {
            guard let prevAction = latestResult?.actionLabel.lowercased() else { return [] }
            let nextList = StudioWorkspaceModel.savedPromptTransitions()[prevAction] ?? []
            return Set(nextList.map { $0.lowercased() })
        }()
        let markovIntentWeights: [String: Double] = {
            guard let prevAction = latestResult?.actionLabel.lowercased() else { return [:] }
            let prevIntent = Self.inferredIntentKey(from: prevAction)
            return StudioWorkspaceModel.savedIntentTransitions()[prevIntent] ?? [:]
        }()
        let decayedHabits = StudioWorkspaceModel.decayedIntentAffinityWeights()
        let mediaScope = currentMediaAffinityScope

        let eligibleCatalog = Self.indexedPromptCatalog.filter { satisfies($0.requirement) }
        if normalizedQuery.count >= 4 {
            scheduleSentenceEmbeddingLookupIfNeeded(for: normalizedQuery, candidates: eligibleCatalog)
        }

        // 10-Language Problem-to-Solution Symptom Graph & Negation/Constraint Intent Signals
        let wantsNoCrop = normalizedQuery.contains("without crop") || normalizedQuery.contains("no crop")
            || normalizedQuery.contains("자르지 말고") || normalizedQuery.contains("안 자르")
            || normalizedQuery.contains("切らずに") || normalizedQuery.contains("不裁剪") || normalizedQuery.contains("不裁切")
            || normalizedQuery.contains("ohne zuschnitt") || normalizedQuery.contains("sin recortar") || normalizedQuery.contains("sans recadrer")
        let wantsNoAudio = normalizedQuery.contains("no audio") || normalizedQuery.contains("without audio") || normalizedQuery.contains("without sound")
            || normalizedQuery.contains("소리 빼") || normalizedQuery.contains("소리 없") || normalizedQuery.contains("음소거")
            || normalizedQuery.contains("無音") || normalizedQuery.contains("静音") || normalizedQuery.contains("静默")
        let wantsLossless = normalizedQuery.contains("lossless") || normalizedQuery.contains("무손실") || normalizedQuery.contains("화질 유지")
            || normalizedQuery.contains("無劣化") || normalizedQuery.contains("无损") || normalizedQuery.contains("無損")
            || normalizedQuery.contains("verlustfrei") || normalizedQuery.contains("sin pérdida") || normalizedQuery.contains("sans perte")
        let wantsKeepBackground = normalizedQuery.contains("keep background") || normalizedQuery.contains("keep the background")
            || normalizedQuery.contains("배경 유지") || normalizedQuery.contains("배경 그대로") || normalizedQuery.contains("背景を残") || normalizedQuery.contains("保留背景")
        let wantsKeepTransparency = normalizedQuery.contains("keep transparency") || normalizedQuery.contains("transparent")
            || normalizedQuery.contains("투명 유지") || normalizedQuery.contains("투명도 유지") || normalizedQuery.contains("透過維持") || normalizedQuery.contains("保留透明")
        let symptomDark = normalizedQuery.contains("too dark") || normalizedQuery.contains("underexposed") || normalizedQuery.contains("어두") || normalizedQuery.contains("어둡") || normalizedQuery.contains("暗") || normalizedQuery.contains("dunkel") || normalizedQuery.contains("oscuro") || normalizedQuery.contains("sombre")
        let symptomBlurry = normalizedQuery.contains("blurry") || normalizedQuery.contains("out of focus") || normalizedQuery.contains("low quality") || normalizedQuery.contains("흐릿") || normalizedQuery.contains("뿌얘") || normalizedQuery.contains("초점") || normalizedQuery.contains("ぼやけ") || normalizedQuery.contains("模糊") || normalizedQuery.contains("unscharf") || normalizedQuery.contains("flou") || normalizedQuery.contains("borros")
        let symptomFlatAudio = normalizedQuery.contains("flat sound") || normalizedQuery.contains("muddy") || normalizedQuery.contains("dull audio") || normalizedQuery.contains("답답") || normalizedQuery.contains("먹먹") || normalizedQuery.contains("こもっ") || normalizedQuery.contains("发闷") || normalizedQuery.contains("dumpf")
        let symptomQuiet = normalizedQuery.contains("too quiet") || normalizedQuery.contains("can't hear") || normalizedQuery.contains("소리 작") || normalizedQuery.contains("소리가 작") || normalizedQuery.contains("목소리 작") || normalizedQuery.contains("声が小さ") || normalizedQuery.contains("声音太小") || normalizedQuery.contains("zu leise")
        let symptomTooBig = normalizedQuery.contains("too big") || normalizedQuery.contains("too large") || normalizedQuery.contains("용량 커") || normalizedQuery.contains("용량이 커") || normalizedQuery.contains("안 보내") || normalizedQuery.contains("重すぎ") || normalizedQuery.contains("太大") || normalizedQuery.contains("zu groß") || normalizedQuery.contains("trop lourd")
        let symptomCrooked = normalizedQuery.contains("crooked") || normalizedQuery.contains("tilted") || normalizedQuery.contains("삐뚤") || normalizedQuery.contains("기울") || normalizedQuery.contains("傾") || normalizedQuery.contains("歪") || normalizedQuery.contains("schief")
        let symptomCantCopy = normalizedQuery.contains("can't copy") || normalizedQuery.contains("unsearchable") || normalizedQuery.contains("안 긁") || normalizedQuery.contains("복사 안") || normalizedQuery.contains("コピーでき") || normalizedQuery.contains("无法复制")
        let symptomOverexposed = normalizedQuery.contains("overexposed") || normalizedQuery.contains("blown") || normalizedQuery.contains("backlit") || normalizedQuery.contains("하이라이트 날아") || normalizedQuery.contains("역광") || normalizedQuery.contains("하얗게") || normalizedQuery.contains("白飛び") || normalizedQuery.contains("过曝") || normalizedQuery.contains("überbelichtet") || normalizedQuery.contains("sobreexpuest")
        let symptomMemorize = normalizedQuery.contains("memorize") || normalizedQuery.contains("exam") || normalizedQuery.contains("spaced") || normalizedQuery.contains("시험") || normalizedQuery.contains("외워") || normalizedQuery.contains("암기") || normalizedQuery.contains("暗記") || normalizedQuery.contains("背诵") || normalizedQuery.contains("auswendig") || normalizedQuery.contains("memoriz")
        let symptomCrowdOrWater = normalizedQuery.contains("remove crowd") || normalizedQuery.contains("silky") || normalizedQuery.contains("waterfall") || normalizedQuery.contains("사람 지워") || normalizedQuery.contains("유동인구") || normalizedQuery.contains("폭포") || normalizedQuery.contains("人混み") || normalizedQuery.contains("丝滑")
        let symptomMissingL10n = normalizedQuery.contains("untranslated") || normalizedQuery.contains("missing key") || normalizedQuery.contains("missing translation") || normalizedQuery.contains("번역 빠진") || normalizedQuery.contains("번역 누락") || normalizedQuery.contains("未翻訳") || normalizedQuery.contains("未翻译")
        let symptomSecretVault = normalizedQuery.contains("secret") || normalizedQuery.contains("confidential") || normalizedQuery.contains("protect file") || normalizedQuery.contains("비밀") || normalizedQuery.contains("기밀") || normalizedQuery.contains("보안 잠금") || normalizedQuery.contains("機密") || normalizedQuery.contains("保密") || normalizedQuery.contains("vertraulich") || normalizedQuery.contains("confidencial")
        let symptomFakeLossless = normalizedQuery.contains("fake flac") || normalizedQuery.contains("real lossless") || normalizedQuery.contains("upsampled") || normalizedQuery.contains("진짜 무손실") || normalizedQuery.contains("가짜 flac") || normalizedQuery.contains("주파수 컷") || normalizedQuery.contains("偽ロスレス") || normalizedQuery.contains("假无损")
        let symptomCertExpiry = normalizedQuery.contains("expir") || normalizedQuery.contains("ssl error") || normalizedQuery.contains("https") || normalizedQuery.contains("만료") || normalizedQuery.contains("유효기간") || normalizedQuery.contains("有効期限") || normalizedQuery.contains("过期")
        let symptomCopyrightProof = normalizedQuery.contains("steal") || normalizedQuery.contains("copyright proof") || normalizedQuery.contains("도용") || normalizedQuery.contains("저작권 증명") || normalizedQuery.contains("숨은 서명") || normalizedQuery.contains("著作権") || normalizedQuery.contains("防盗图")

        for entry in eligibleCatalog {
            let entryIntent = entry.intentKey
            let exactMarkovBoost = markovNextLower.contains(entry.lowerPrompt) ? 8 : 0
            let intentMarkovBoost = min(7, Int(((markovIntentWeights[entryIntent] ?? 0) * 1.6).rounded()))
            let habitBoost = min(5, Int(((decayedHabits["\(mediaScope):\(entryIntent)"] ?? 0) * 0.6).rounded()))
            let sentenceBoost = normalizedQuery.count >= 4
                ? Self.cachedSentenceSimilarityBoost(for: normalizedQuery, entryID: entry.item.id)
                : 0
            var symptomConstraintBoost = 0
            if wantsNoCrop {
                if entry.item.id.contains("pad") || entry.lowerPrompt.contains("without cropping") || entry.lowerPrompt.contains("fit") { symptomConstraintBoost += 14 }
                else if entry.item.id.contains("crop") { symptomConstraintBoost -= 16 }
            }
            if wantsNoAudio {
                if entry.item.id.contains("mute") { symptomConstraintBoost += 16 }
                else if entry.item.id.contains("transcribe") || entry.item.id.contains("srt") { symptomConstraintBoost -= 14 }
            }
            if wantsLossless {
                if entry.item.id.contains("flac") || entry.item.id.contains("png") || entry.item.id.contains("upscale") { symptomConstraintBoost += 12 }
                else if entry.item.id.contains("compress") { symptomConstraintBoost -= 10 }
            }
            if wantsKeepBackground {
                if entry.item.id.contains("nobg") || entry.item.id.contains("remove-bg") { symptomConstraintBoost -= 18 }
                else if entry.item.id.contains("enhance") || entry.item.id.contains("bokeh") || entry.item.id.contains("color-pop") { symptomConstraintBoost += 10 }
            }
            if wantsKeepTransparency {
                if entry.item.id.contains("png") || entry.item.id.contains("webp") { symptomConstraintBoost += 10 }
                else if entry.item.id.contains("jpg") || entry.item.id.contains("jpeg") { symptomConstraintBoost -= 14 }
            }
            if symptomDark && (entry.item.id.contains("enhance") || entry.item.id.contains("horizon")) { symptomConstraintBoost += 16 }
            if symptomBlurry && (entry.item.id.contains("upscale") || entry.item.id.contains("enhance") || entry.item.id.contains("clean-scan")) { symptomConstraintBoost += 16 }
            if symptomFlatAudio && (entry.item.id.contains("master") || entry.item.id.contains("voice") || entry.item.id.contains("spatial-8d")) { symptomConstraintBoost += 16 }
            if symptomQuiet && (entry.item.id.contains("voice") || entry.item.id.contains("normalize") || entry.item.id.contains("clean") || entry.item.id.contains("master")) { symptomConstraintBoost += 16 }
            if symptomTooBig && (entry.item.id.contains("compress") || entry.item.id.contains("webp") || entry.item.id.contains("10mb")) { symptomConstraintBoost += 16 }
            if symptomCrooked && (entry.item.id.contains("horizon") || entry.item.id.contains("enhance") || entry.item.id.contains("scan")) { symptomConstraintBoost += 16 }
            if symptomCantCopy && (entry.item.id.contains("searchable") || entry.item.id.contains("ocr") || entry.item.id.contains("markdown")) { symptomConstraintBoost += 16 }
            if symptomOverexposed && (entry.item.id.contains("raw-hdr") || entry.item.id.contains("enhance")) { symptomConstraintBoost += 17 }
            if symptomMemorize && (entry.item.id.contains("anki") || entry.item.id.contains("flashcard") || entry.item.id.contains("study")) { symptomConstraintBoost += 17 }
            if symptomCrowdOrWater && entry.item.id.contains("long-exposure") { symptomConstraintBoost += 17 }
            if symptomMissingL10n && entry.item.id.contains("xcstrings") { symptomConstraintBoost += 18 }
            if symptomSecretVault && entry.item.id.contains("vault") { symptomConstraintBoost += 18 }
            if symptomFakeLossless && entry.item.id.contains("spectrogram") { symptomConstraintBoost += 19 }
            if symptomCertExpiry && entry.item.id.contains("cert-") { symptomConstraintBoost += 18 }
            if symptomCopyrightProof && entry.item.id.contains("seal-") { symptomConstraintBoost += 17 }

            let beforeCount = scored.count
            evaluateIndexed(
                item: entry.item,
                lowerPrompt: entry.lowerPrompt,
                promptWords: entry.promptWords,
                promptWordSet: entry.promptWordSet,
                promptChosung: entry.promptChosung,
                compactPrompt: entry.compactPrompt,
                lowerKeywords: entry.lowerKeywords,
                lowerKeywordSet: entry.lowerKeywordSet,
                keywordChosungs: entry.keywordChosungs,
                foldedAccentTokens: entry.foldedAccentTokens,
                category: entry.category,
                contextBoost: exactMarkovBoost + intentMarkovBoost + habitBoost + sentenceBoost + symptomConstraintBoost
            )
            // Pure conceptual phrase match via NLEmbedding.sentenceEmbedding OR natural symptom match when zero literal keywords overlapped
            if scored.count == beforeCount && (sentenceBoost >= 11 || symptomConstraintBoost >= 14) && !seenPrompts.contains(entry.lowerPrompt) {
                let signalBoost = signalRelevanceBoost(for: entry.item.id, keywords: entry.lowerKeywords, category: entry.category)
                seenPrompts.insert(entry.lowerPrompt)
                scored.append((entry.item, entry.category, sentenceBoost + symptomConstraintBoost + exactMarkovBoost + intentMarkovBoost + habitBoost + signalBoost))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.item.prompt.count < rhs.item.prompt.count
        }

        // Maximal Marginal Relevance (MMR) Diversity Re-Ranking (capped to top 24 candidates for sub-millisecond typing):
        // picks top 5 candidates balancing raw relevance against Jaccard token overlap,
        // category spread, and intent-bucket uniqueness so every row offers a genuinely distinct workflow.
        var remaining = scored.prefix(24).map { entry in
            (
                item: entry.item,
                category: entry.category,
                score: Double(entry.score),
                tokens: Self.semanticDeduplicationTokens(for: entry.item.prompt),
                intent: Self.inferredIntentKey(from: entry.item.prompt)
            )
        }
        var finalResults: [StudioSuggestionItem] = []
        var usedCategories: [StudioSuggestionCategory: Int] = [:]
        var usedIntents = Set<String>()
        var selectedTokenSets: [Set<String>] = []

        while finalResults.count < 5 && !remaining.isEmpty {
            var bestIdx: Int?
            var bestMMR = -Double.infinity

            for idx in remaining.indices {
                let cand = remaining[idx]
                if Self.isSemanticallyDuplicate(cand.item.prompt, existingTokenSets: selectedTokenSets) {
                    continue
                }
                let maxOverlap: Double = selectedTokenSets.map { existing -> Double in
                    guard !cand.tokens.isEmpty, !existing.isEmpty else { return 0 }
                    let inter = Double(cand.tokens.intersection(existing).count)
                    let union = Double(cand.tokens.union(existing).count)
                    return union > 0 ? (inter / union) : 0
                }.max() ?? 0

                let catPenalty = Double(usedCategories[cand.category, default: 0]) * 3.5
                let intentPenalty = usedIntents.contains(cand.intent) ? 5.0 : 0.0
                let mmr = cand.score - (maxOverlap * 16.0) - catPenalty - intentPenalty
                if mmr > bestMMR {
                    bestMMR = mmr
                    bestIdx = idx
                }
            }

            guard let pickIdx = bestIdx else { break }
            let picked = remaining.remove(at: pickIdx)
            finalResults.append(picked.item)
            usedCategories[picked.category, default: 0] += 1
            usedIntents.insert(picked.intent)
            selectedTokenSets.append(picked.tokens)
        }
        return finalResults
    }

    /// Returns smart highlight tokens (raw query + Korean stems + QWERTY<->Dubeolsik layout-corrected tokens)
    /// so matched words light up in the suggestion list even when typing particles or mistyped layouts.
    func resolvedHighlightTokens(for rawQuery: String) -> [String] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed == cachedHighlightQuery {
            return cachedHighlightTokens
        }
        var tokens: [String] = []
        var seen = Set<String>()
        func collect(_ text: String) {
            for part in Self.tokenizeWords(in: text) where part.count >= 2 || (!part.allSatisfy(\.isASCII) && part.count >= 1) {
                let lower = part.lowercased()
                if seen.insert(lower).inserted { tokens.append(part) }
                let stem = Self.normalizedKoreanStem(lower)
                if stem.count >= 2, stem != lower, seen.insert(stem).inserted {
                    tokens.append(stem)
                }
                // Also include high-precision conversational synonyms so typing "누끼", "전자책", or "벡터"
                // organically illuminates matching target concepts in localized suggestions.
                if let syns = Self.conversationalSynonyms[lower] ?? Self.conversationalSynonyms[stem] {
                    for syn in syns.prefix(3) where syn.count >= 2 && seen.insert(syn).inserted {
                        tokens.append(syn)
                    }
                }
            }
        }
        collect(trimmed)
        if let corrected = Self.layoutCorrectedQueryIfNeeded(trimmed) {
            collect(corrected)
        }
        cachedHighlightQuery = trimmed
        cachedHighlightTokens = tokens
        return tokens
    }

    /// Dynamically composes a single executable 2-to-3-step workflow prompt when the user types
    /// multiple distinct intents in one query (e.g. "배경 제거 webp", "자막 8mb", "trim margins webp").
    private func synthesizeMultiStepQuerySuggestion(for q: String) -> StudioSuggestionItem? {
        var clauses: [String] = []

        if satisfies(.image) {
            if q.contains("배경") || q.contains("누끼") || q.contains("background") || q.contains("cutout") || q.contains("背景") || q.contains("hintergrund") || q.contains("fondo") || q.contains("arrière-plan") || q.contains("sfondo") || q.contains("fundo") {
                clauses.append(String(localized: "remove background"))
            }
            if q.contains("여백") || q.contains("margin") || q.contains("trim") || q.contains("余白") || q.contains("留白") || q.contains("rand") || q.contains("marge") || q.contains("margen") || q.contains("margine") {
                clauses.append(String(localized: "auto-trim outer margins"))
            }
            if q.contains("모자이크") || q.contains("얼굴") || q.contains("face") || q.contains("mosaic") || q.contains("モザイク") || q.contains("顔") || q.contains("马赛克") || q.contains("馬賽克") || q.contains("gesicht") || q.contains("visage") || q.contains("rostro") || q.contains("volto") {
                clauses.append(String(localized: "mosaic faces"))
            }
            if q.contains("exif") || q.contains("gps") || q.contains("위치") || q.contains("位置") {
                clauses.append(String(localized: "scrub GPS/EXIF metadata"))
            }
            if q.contains("보정") || q.contains("enhance") || q.contains("수평") || q.contains("補正") || q.contains("增强") || q.contains("增強") || q.contains("verbesser") || q.contains("amélior") || q.contains("mejor") || q.contains("miglior") || q.contains("melhor") {
                clauses.append(String(localized: "auto-level and enhance"))
            }
            if q.contains("1:1") || q.contains("정사각") || q.contains("square") || q.contains("正方形") || q.contains("quadrat") || q.contains("carré") || q.contains("cuadrad") {
                clauses.append(String(localized: "fit on a clean 1:1 square"))
            } else if q.contains("4:5") {
                clauses.append(String(localized: "smart-crop to 4:5"))
            }
            if q.contains("webp") {
                clauses.append(String(localized: "convert to WebP"))
            } else if q.contains("avif") {
                clauses.append(String(localized: "convert to AVIF"))
            } else if q.contains("pdf") {
                clauses.append(String(localized: "combine into a PDF"))
            } else if q.contains("스티커") || q.contains("sticker") || q.contains("ステッカー") || q.contains("贴纸") || q.contains("貼紙") {
                clauses.append(String(localized: "add a white die-cut sticker border"))
            }
        } else if satisfies(.video) {
            if q.contains("무음") || q.contains("점프컷") || q.contains("silence") || q.contains("jumpcut") || q.contains("無音") || q.contains("静音") || q.contains("靜音") || q.contains("stille") || q.contains("silenc") {
                clauses.append(String(localized: "cut silent pauses"))
            }
            if q.contains("음소거") || q.contains("mute") || q.contains("ミュート") || q.contains("stumm") || q.contains("muet") || q.contains("silenciar") {
                clauses.append(String(localized: "mute audio"))
            }
            if q.contains("9:16") || q.contains("세로") || q.contains("쇼츠") || q.contains("릴스") || q.contains("shorts") || q.contains("reels") || q.contains("縦") || q.contains("竖屏") || q.contains("豎屏") {
                clauses.append(String(localized: "reframe to 9:16 vertical"))
            }
            if q.contains("이중") || q.contains("bilingual") || q.contains("dual") {
                clauses.append(String(localized: "create bilingual dual-language subtitles"))
            } else if q.contains("자막") || q.contains("subtitle") || q.contains("caption") || q.contains("字幕") || q.contains("untertitel") || q.contains("sous-titr") || q.contains("subtítul") || q.contains("sottotitol") || q.contains("legenda") {
                clauses.append(String(localized: "burn synchronized subtitles"))
            }
            if q.contains("압축") || q.contains("compress") || q.contains("mb") || q.contains("메가") || q.contains("圧縮") || q.contains("压缩") || q.contains("壓縮") || q.contains("komprim") || q.contains("comprim") {
                // Parameter-fused MB extraction (e.g. "자막 15mb" -> "compress under 15 MB")
                var targetMBStr = "10"
                if let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(?:mb|메가)"#, options: .caseInsensitive),
                   let match = regex.firstMatch(in: q, range: NSRange(location: 0, length: (q as NSString).length)),
                   let r = Range(match.range(at: 1), in: q),
                   let val = Double(q[r]), val >= 1, val <= 4096 {
                    targetMBStr = val.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(val))" : String(format: "%.1f", val)
                }
                clauses.append(String(localized: "compress under \(targetMBStr) MB"))
            }
        } else if satisfies(.audio) {
            if q.contains("목소리") || q.contains("선명") || q.contains("clarity") || q.contains("voice") || q.contains("音声") || q.contains("声") || q.contains("人声") || q.contains("人聲") || q.contains("stimme") || q.contains("voix") || q.contains("voz") || q.contains("voce") {
                clauses.append(String(localized: "enhance voice clarity"))
            }
            if q.contains("무음") || q.contains("silence") || q.contains("無音") || q.contains("静音") || q.contains("靜音") {
                clauses.append(String(localized: "trim silence"))
            }
            if q.contains("정규화") || q.contains("normalize") || q.contains("音量") || q.contains("normalis") || q.contains("normaliz") {
                clauses.append(String(localized: "normalize loudness"))
            }
            if q.contains("전사") || q.contains("요약") || q.contains("회의") || q.contains("transcribe") || q.contains("summarize") || q.contains("文字起こし") || q.contains("要約") || q.contains("转录") || q.contains("轉錄") || q.contains("transkrib") || q.contains("zusammenfass") || q.contains("résum") || q.contains("resum") {
                clauses.append(String(localized: "transcribe and summarize"))
            }
            if q.contains("mp3") {
                clauses.append(String(localized: "export as MP3"))
            } else if q.contains("파형") || q.contains("waveform") || q.contains("波形") {
                clauses.append(String(localized: "render a waveform video"))
            }
        } else if satisfies(.pdf) || satisfies(.text) {
            if q.contains("ocr") || q.contains("검색") || q.contains("searchable") || q.contains("検索") || q.contains("搜索") || q.contains("搜尋") {
                clauses.append(String(localized: "make searchable with Vision OCR"))
            }
            if q.contains("요약") || q.contains("summarize") || q.contains("要約") || q.contains("摘要") || q.contains("总结") || q.contains("總結") || q.contains("zusammenfass") || q.contains("résum") || q.contains("resum") || q.contains("riassum") {
                clauses.append(String(localized: "summarize key points"))
            }
            if q.contains("번역") || q.contains("translate") || q.contains("翻訳") || q.contains("翻译") || q.contains("翻譯") || q.contains("übersetz") || q.contains("tradui") || q.contains("traduc") || q.contains("tradur") || q.contains("traduz") {
                if q.contains("english") || q.contains("영어") || q.contains("영문") {
                    clauses.append(String(localized: "translate naturally into English"))
                } else if q.contains("japanese") || q.contains("일본어") || q.contains("일어") {
                    clauses.append(String(localized: "translate naturally into Japanese"))
                } else if q.contains("korean") || q.contains("한국어") || q.contains("한글") {
                    clauses.append(String(localized: "translate naturally into Korean"))
                } else {
                    clauses.append(String(localized: "translate naturally"))
                }
            }
            if q.contains("마크다운") || q.contains("markdown") {
                clauses.append(String(localized: "convert into structured Markdown"))
            }
            if q.contains("태그") || q.contains("tag") || q.contains("키워드") {
                clauses.append(String(localized: "extract semantic topics and tags"))
            }
            if q.contains("다크") || q.contains("dark") || q.contains("ダーク") || q.contains("深色") || q.contains("dunkel") || q.contains("sombre") || q.contains("oscuro") || q.contains("scuro") || q.contains("escuro") {
                clauses.append(String(localized: "convert to Dark Mode"))
            }
            if q.contains("압축") || q.contains("compress") || q.contains("圧縮") || q.contains("压缩") || q.contains("壓縮") || q.contains("komprim") || q.contains("comprim") {
                clauses.append(String(localized: "compress file size"))
            }
            if q.contains("슬라이드") || q.contains("slide") || q.contains("スライド") || q.contains("幻灯片") || q.contains("簡報") || q.contains("folie") || q.contains("diapositive") || q.contains("diapositiva") {
                clauses.append(String(localized: "build a presentation slide deck"))
            }
        }

        guard clauses.count >= 2 else { return nil }
        let picked = Array(clauses.prefix(3))
        let joined = ListFormatter.localizedString(byJoining: picked)
        let capitalized = joined.prefix(1).uppercased() + joined.dropFirst()
        return StudioSuggestionItem(
            id: "synth-multi-\(capitalized.hashValue)",
            prompt: capitalized,
            siriHint: capitalized
        )
    }

    private static let searchablePromptCatalog: [StudioSearchableSuggestion] = [
        StudioSearchableSuggestion(
            id: "cat-vector-svg",
            prompt: String(localized: "Vectorize this graphic into a crisp scalable SVG (.svg)"),
            siriHint: String(localized: "\"Vectorize image to SVG in Studio\""),
            keywords: ["svg", "vector", "vectorize", "scalable", "bezier", "logo", "sketch", "icon", "figma", "illustrator", "벡터", "벡터화", "로고", "아이콘", "스케치", "ベクター", "矢量", "向量", "vektor", "vectorizar", "vectoriser", "vettoriale"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-publish-epub",
            prompt: String(localized: "Publish this document as an Apple Books eBook (.epub)"),
            siriHint: String(localized: "\"Publish Apple Books eBook in Studio\""),
            keywords: ["epub", "ebook", "apple books", "books", "publish", "book", "kindle", "reader", "전자책", "이북", "출판", "애플북스", "도서", "電子書籍", "电子书", "電子書", "libro electrónico", "livre numérique"],
            requirement: .anyFile,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-extract-lut-cube",
            prompt: String(localized: "Extract this photo's film color DNA as a 3D LUT (.cube)"),
            siriHint: String(localized: "\"Extract 3D color LUT in Studio\""),
            keywords: ["lut", "cube", "3d lut", "color dna", "film", "cinema", "color grade", "davinci", "final cut", "lightroom", "색감", "색감추출", "컬러그레이딩", "필름색감", "파이널컷", "다빈치", "カラーグレーディング", "调色", "調色", "farblook", "etalonnage", "gradazione"],
            requirement: .anyFile,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-apply-lut-grade",
            prompt: String(localized: "Transfer the film color grade from the second photo onto the first"),
            siriHint: String(localized: "\"Transfer photo color grade with 3D LUT in Studio\""),
            keywords: ["lut", "cube", "apply lut", "transfer color", "color match", "grade", "film", "색감적용", "색감이식", "색감복사", "컬러매치", "색보정", "色合わせ", "仿色", "色彩迁移"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-beat-visualizer-mp4",
            prompt: String(localized: "Create a beat-synced 32-band FFT music visualizer video (.mp4)"),
            siriHint: String(localized: "\"Create beat-synced visualizer video in Studio\""),
            keywords: ["bpm", "beat", "visualizer", "spectrum", "fft", "music video", "audio visualizer", "mp4", "비트", "비트싱크", "비주얼라이저", "스펙트럼", "음악영상", "ビートビジュアライザー", "节拍可视化", "節拍視覺化", "visualizador", "visualiseur"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-kanban-action-board",
            prompt: String(localized: "Turn this into an interactive Kanban action board (.html)"),
            siriHint: String(localized: "\"Create Kanban action board in Studio\""),
            keywords: ["kanban", "sprint", "board", "action items", "tasks", "todo", "meeting", "jira", "trello", "html", "칸반", "칸반보드", "액션보드", "할일보드", "스프린트", "업무정리", "カンバン", "看板", "tablero kanban", "tableau kanban"],
            requirement: .anyFile,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-spatial-usdz-3d",
            prompt: String(localized: "Turn this photo into an interactive 3D AR model (.usdz)"),
            siriHint: String(localized: "\"Create 3D AR spatial model in Studio\""),
            keywords: ["usdz", "3d", "ar", "spatial", "diorama", "sculpture", "model", "quicklook", "vision", "공간", "입체", "3d모델", "ar모델", "증강현실", "액자", "3dモデル", "空間モデル", "3d模型", "3d-modell", "modelo 3d", "modèle 3d", "modello 3d"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-twohost-podcast-m4a",
            prompt: String(localized: "Turn this document into a two-host AI podcast discussion (.m4a)"),
            siriHint: String(localized: "\"Create two-host AI podcast in Studio\""),
            keywords: ["podcast", "two-host", "hosts", "dialogue", "conversation", "notebooklm", "audio", "m4a", "discussion", "팟캐스트", "두명", "대화", "대담", "라디오", "음성요약", "対談ポッドキャスト", "ポッドキャスト", "双人播客", "雙人播客", "dialog-podcast", "podcast conversacional", "podcast à deux", "podcast a due voci"],
            requirement: .anyFile,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-geo-route-gpx",
            prompt: String(localized: "Map photo GPS coordinates into an interactive Apple Maps route (.gpx)"),
            siriHint: String(localized: "\"Create GPS route map in Studio\""),
            keywords: ["gpx", "gps", "map", "route", "atlas", "waypoints", "travel", "location", "apple maps", "지도", "경로", "여행경로", "위치지도", "gps경로", "ルートマップ", "地図", "路线图", "路線圖", "gps-route", "ruta gps", "itinéraire gps", "percorso gps", "rota gps"],
            requirement: .anyFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-code-architecture-html",
            prompt: String(localized: "Map this code into an interactive architecture blueprint (.html)"),
            siriHint: String(localized: "\"Create code architecture blueprint in Studio\""),
            keywords: ["code", "architecture", "blueprint", "diagram", "mermaid", "dependencies", "symbols", "swift", "python", "typescript", "html", "코드", "아키텍처", "구조도", "청사진", "의존성", "다이어그램", "コード分析", "アーキテクチャ図", "代码架构", "程式碼架構", "code-architektur", "arquitectura de código", "architecture du code", "architettura del codice", "arquitetura de código"],
            requirement: .text,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-spatial-parallax-3d",
            prompt: String(localized: "Turn this photo into an interactive 3D spatial depth card (.html)"),
            siriHint: String(localized: "\"Create 3D spatial photo card in Studio\""),
            keywords: ["spatial", "3d", "parallax", "depth", "card", "tilt", "vision", "html", "공간", "입체", "시차", "3d카드", "공간카드", "공간사진", "3d空間", "視差", "视差", "räumlich", "espacial", "spaziale"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-knowledge-graph-html",
            prompt: String(localized: "Map key concepts into an interactive knowledge graph (.html)"),
            siriHint: String(localized: "\"Create interactive knowledge graph in Studio\""),
            keywords: ["knowledge", "graph", "concept", "map", "entities", "relations", "mindmap", "html", "지식", "지식그래프", "개념도", "개념맵", "관계도", "ナレッジグラフ", "知识图谱", "知識圖譜", "wissensgraph", "grafo", "graphe"],
            requirement: .anyFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-audio-briefing-m4a",
            prompt: String(localized: "Turn this document into a playable AI audio briefing (.m4a)"),
            siriHint: String(localized: "\"Create AI audio briefing in Studio\""),
            keywords: ["audio", "briefing", "spoken", "podcast", "listen", "voice", "narrate", "m4a", "오디오브리핑", "음성브리핑", "문서듣기", "브리핑", "音声ブリーフィング", "音频简报", "音訊簡報", "audiobriefing", "resumen en audio", "briefing audio"],
            requirement: .anyFile,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-travel-journal-html",
            prompt: String(localized: "Build an interactive travel photo map & journal webpage (.html)"),
            siriHint: String(localized: "\"Create travel photo journal in Studio\""),
            keywords: ["travel", "journal", "map", "gps", "trip", "diary", "photo", "route", "html", "여행", "여행저널", "여행지도", "포토저널", "지도", "여행기록", "旅行", "マップ", "ジャーナル", "旅行日志", "地图", "旅行日誌", "地圖", "reisetagebuch", "diario de viaje", "carnet de voyage", "diario di viaggio", "diário de viagem"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-brand-color-system-html",
            prompt: String(localized: "Build an interactive brand color system & WCAG style guide (.html)"),
            siriHint: String(localized: "\"Create brand color system in Studio\""),
            keywords: ["brand", "color", "system", "palette", "style", "guide", "wcag", "token", "swiftui", "css", "hex", "브랜드", "컬러시스템", "스타일가이드", "팔레트", "디자인토큰", "색상", "ブランド", "カラーシステム", "配色", "品牌色", "设计规范", "設計規範", "farbsystem", "paleta", "système de couleurs", "sistema colori"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-podcast-shownotes-html",
            prompt: String(localized: "Build an interactive podcast show notes & transcript webpage (.html)"),
            siriHint: String(localized: "\"Create podcast show notes in Studio\""),
            keywords: ["podcast", "shownotes", "show", "notes", "episode", "chapters", "transcript", "quotes", "lecture", "html", "팟캐스트", "쇼노트", "방송노트", "챕터", "전사", "강의노트", "ポッドキャスト", "ショーノート", "播客", "节目笔记", "節目筆記", "folgennotizen", "notas del podcast", "notes d'épisode", "note episodio"],
            requirement: .audioOrVideo,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-expense-ledger-csv",
            prompt: String(localized: "Extract receipts and invoices into an expense ledger CSV"),
            siriHint: String(localized: "\"Extract expense ledger CSV with Studio\""),
            keywords: ["expense", "ledger", "receipt", "receipts", "invoice", "csv", "accounting", "spend", "budget", "영수증", "청구서", "지출", "경비", "장부", "가계부", "정산", "レシート", "領収書", "経費", "支出", "收据", "发票", "报销", "收據", "發票", "報銷", "quittung", "ausgaben", "recibo", "gastos", "reçu", "dépenses", "ricevuta", "spese", "despesas"],
            requirement: .imageOrPDF,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-audiogram-quote-video",
            prompt: String(localized: "Turn the standout quote into an animated audiogram video"),
            siriHint: String(localized: "\"Create audiogram quote video in Studio\""),
            keywords: ["audiogram", "quote", "podcast", "voice", "waveform", "video", "mp4", "clip", "social", "오디오그램", "명언영상", "팟캐스트", "파형영상", "음성영상", "オーディオグラム", "音声動画", "音频视频", "音訊影片", "audiogramm", "audiograma", "audiogramme"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-interactive-data-dashboard",
            prompt: String(localized: "Build an interactive Liquid Glass data dashboard webpage (.html)"),
            siriHint: String(localized: "\"Create interactive data dashboard in Studio\""),
            keywords: ["dashboard", "data", "csv", "json", "analytics", "chart", "kpi", "interactive", "html", "webpage", "대시보드", "데이터분석", "시각화", "차트", "인터랙티브", "ダッシュボード", "データ分析", "仪表盘", "数据分析", "儀表板", "數據分析", "datenanalyse", "panel", "tableau de bord", "cruscotto", "painel"],
            requirement: .anyFile,
            category: .creative
        ),
        // Newly added Apple-framework Studio capabilities (Depth-Layered Cover Poster, Interactive Executive Briefing HTML, Product Studio Packshot, Calendar ICS Extractor, Smart Video Thumbnail Pack, Interactive Study Sheet HTML, Cinematic Depth Bokeh, Vision 26 Documents, Structured JSON, Media Chapters, Studio Backdrop, Color Pop, AI Doc Comparison, Document Risk Audit, Apple Translation, ImagePlayground, Content Tagging)
        StudioSearchableSuggestion(
            id: "cat-depth-cover-poster",
            prompt: String(localized: "Turn this photo into a depth-layered magazine cover poster"),
            siriHint: String(localized: "\"Create depth-layered cover poster in Studio\""),
            keywords: ["magazine", "cover", "poster", "depth", "editorial", "typography", "lockscreen", "title", "매거진", "잡지", "표지", "포스터", "깊이", "타이포", "雑誌", "表紙", "ポスター", "杂志", "封面", "海报", "雜誌", "海報", "titelseite", "portada", "couverture", "copertina", "capa"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-interactive-briefing",
            prompt: String(localized: "Turn this into an interactive executive briefing webpage (.html)"),
            siriHint: String(localized: "\"Create interactive executive briefing in Studio\""),
            keywords: ["briefing", "executive", "dashboard", "webpage", "microsite", "html", "report", "kpi", "interactive", "브리핑", "웹페이지", "리포트", "대시보드", "보고서", "인터랙티브", "ブリーフィング", "レポート", "简报", "簡報", "bericht", "informe", "rapport", "rapporto", "relatório"],
            requirement: .anyFile,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-product-packshot",
            prompt: String(localized: "Turn this into a studio product packshot with grounded shadow"),
            siriHint: String(localized: "\"Create product studio packshot in Studio\""),
            keywords: ["product", "packshot", "studio", "shadow", "ecommerce", "catalog", "object", "clean", "제품", "상품", "스튜디오", "그림자", "쇼핑몰", "누끼", "商品写真", "スタジオ", "产品图", "商品圖", "produktfoto", "producto", "produit", "prodotto", "produto"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-calendar-ics",
            prompt: String(localized: "Extract event details into an Apple Calendar (.ics) invite"),
            siriHint: String(localized: "\"Extract calendar event with Studio\""),
            keywords: ["calendar", "ics", "event", "invite", "schedule", "date", "ticket", "poster", "appointment", "캘린더", "일정", "일정추출", "초대장", "티켓", "カレンダー", "予定", "日历", "日程", "行事曆", "kalender", "calendario", "calendrier"],
            requirement: .anyFile,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-video-thumb-pack",
            prompt: String(localized: "Pick top 3 sharpest hero thumbnails with Vision AI"),
            siriHint: String(localized: "\"Generate smart video thumbnail pack in Studio\""),
            keywords: ["thumbnail", "thumbnails", "pack", "top 3", "hero", "frame", "cover", "youtube", "vision", "썸네일", "썸네일팩", "대표이미지", "표지", "サムネイル", "封面", "缩略图", "縮圖", "miniatur", "miniatura", "miniature"],
            requirement: .video,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-study-sheet-html",
            prompt: String(localized: "Turn this into an interactive flashcard & quiz study guide"),
            siriHint: String(localized: "\"Create interactive study sheet in Studio\""),
            keywords: ["study", "guide", "flashcard", "flashcards", "quiz", "interactive", "html", "lecture", "exam", "학습", "스터디", "플래시카드", "퀴즈", "요약노트", "試験", "クイズ", "単語帳", "学习", "测验", "測驗", "lern", "cuestionario", "révision"],
            requirement: .anyFile,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-depth-bokeh",
            prompt: String(localized: "Apply cinematic portrait bokeh depth blur with Vision"),
            siriHint: String(localized: "\"Apply cinematic depth bokeh in Studio\""),
            keywords: ["bokeh", "depth", "portrait", "cinematic", "blur", "background", "lens", "dslr", "아웃포커싱", "보케", "배경흐림", "인물모드", "심도", "ボケ", "背景ぼかし", "背景虚化", "景深", "tiefenschärfe", "desenfoque", "flou"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-doc-compare-ai",
            prompt: String(localized: "Compare these documents and highlight key differences with AI"),
            siriHint: String(localized: "\"Compare documents with Studio AI\""),
            keywords: ["compare", "diff", "difference", "differences", "contract", "version", "pdf", "document", "비교", "차이점", "문서비교", "버전비교", "比較", "差分", "对比", "差異", "vergleichen", "comparar", "comparer", "confrontare"],
            requirement: .multipleFiles,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-color-pop",
            prompt: String(localized: "Keep subject in vivid color with a monochrome background"),
            siriHint: String(localized: "\"Apply selective color pop in Studio\""),
            keywords: ["color", "pop", "selective", "monochrome", "bw", "black", "white", "background", "subject", "portrait", "컬러팝", "배경흑백", "흑백배경", "피사체강조", "선택색상", "モノクロ背景", "カラーポップ", "黑白背景", "留色", "schwarzweiß", "fond noir"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-doc-risk-audit",
            prompt: String(localized: "Audit this document for key risks, deadlines, and action items"),
            siriHint: String(localized: "\"Audit document risks with Studio\""),
            keywords: ["audit", "risk", "risks", "contract", "clause", "deadline", "deadlines", "action", "review", "legal", "policy", "리스크", "위험", "계약서검토", "주의사항", "독소조항", "기한", "감사", "リスク", "契約チェック", "风险", "風險", "risiko", "riesgo", "risque", "rischio"],
            requirement: .imageOrPDF,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-social-pack",
            prompt: String(localized: "Generate a 4-aspect social crop pack (1:1, 4:5, 9:16, 16:9)"),
            siriHint: String(localized: "\"Create social media crop pack in Studio\""),
            keywords: ["social", "crop", "pack", "kit", "aspect", "ratio", "instagram", "reels", "shorts", "1:1", "4:5", "9:16", "16:9", "소셜팩", "비율별", "크롭팩", "인스타", "릴스", "쇼츠", "SNS用", "ソーシャル", "社媒裁剪", "社群裁切", "zuschnitt", "recorte", "recadrage", "ritaglio"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-clean-scan",
            prompt: String(localized: "Remove shadows and enhance into a crisp clean scan"),
            siriHint: String(localized: "\"Enhance clean document scan in Studio\""),
            keywords: ["scan", "clean", "document", "receipt", "whiteboard", "shadow", "contrast", "binarize", "print", "스캔", "문서스캔", "그림자제거", "영수증보정", "화이트보드", "スキャン", "書類補正", "扫描增强", "掃描增強", "dokument scannen", "escanear", "numériser", "scansiona"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-doc-share-draft",
            prompt: String(localized: "Draft a ready-to-send email summary for sharing this file"),
            siriHint: String(localized: "\"Draft share email from file in Studio\""),
            keywords: ["email", "draft", "message", "share", "reply", "send", "summary", "colleague", "이메일", "메일초안", "공유메시지", "답장초안", "전달메일", "メール下書き", "共有メッセージ", "邮件草稿", "郵件草稿", "e-mail entwurf", "borrador correo", "brouillon email", "bozza email", "rascunho"],
            requirement: .anyFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-doc-json",
            prompt: String(localized: "Extract structured fields and items into clean JSON"),
            siriHint: String(localized: "\"Extract structured JSON data with Studio\""),
            keywords: ["json", "structured", "receipt", "invoice", "form", "ticket", "fields", "extract", "data", "vision", "영수증", "청구서", "견적서", "구조화", "데이터추출", "제이슨", "レシート", "領収書", "構造化", "收据", "发票", "收據", "發票", "quittung", "rechnung", "recibo", "factura", "reçu", "facture", "ricevuta", "fattura"],
            requirement: .imageOrPDF,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-media-chapters",
            prompt: String(localized: "Generate timestamped chapters and executive summary brief"),
            siriHint: String(localized: "\"Generate media chapters with Studio\""),
            keywords: ["chapters", "chapter", "timestamp", "timestamps", "youtube", "podcast", "brief", "outline", "summary", "highlights", "챕터", "타임스탬프", "구간요약", "유튜브챕터", "팟캐스트", "요약", "チャプター", "タイムスタンプ", "章节", "時間軸", "章節", "kapitel", "capítulos", "chapitres", "capitoli"],
            requirement: .audioVideoOrText,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-studio-backdrop",
            prompt: String(localized: "Place subject onto a studio-lit gradient backdrop"),
            siriHint: String(localized: "\"Apply studio lighting backdrop in Studio\""),
            keywords: ["studio", "backdrop", "lighting", "portrait", "gradient", "background", "headshot", "profile", "product", "vision", "스튜디오배경", "조명배경", "그라데이션배경", "프로필사진", "배경교체", "スタジオ背景", "照明背景", "摄影棚背景", "攝影棚背景", "hintergrund", "fondo", "arrière-plan", "sfondo", "fundo"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-doc-markdown",
            prompt: String(localized: "Convert this document into clean structured Markdown"),
            siriHint: String(localized: "\"Convert document to structured Markdown in Studio\""),
            keywords: ["markdown", "md", "document", "structure", "table", "list", "heading", "vision", "ocr", "scan", "receipt", "pdf", "마크다운", "구조화", "문서변환", "문서구조", "표", "스캔", "정리"],
            requirement: .imageOrPDF,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-bilingual-srt",
            prompt: String(localized: "Create bilingual dual-language SRT subtitles with Apple Translation"),
            siriHint: String(localized: "\"Create bilingual subtitles in Studio\""),
            keywords: ["bilingual", "dual", "subtitle", "subtitles", "srt", "vtt", "translate", "translation", "apple", "language", "이중자막", "이중", "한영자막", "듀얼자막", "자막번역", "자막", "번역"],
            requirement: .audioVideoOrText,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-playground-create",
            prompt: String(localized: "Generate an original illustration with Apple Image Playground"),
            siriHint: String(localized: "\"Create artwork with Image Playground in Studio\""),
            keywords: ["image", "playground", "illustration", "animation", "sketch", "artwork", "generate", "draw", "ai", "create", "이미지플레이그라운드", "플레이그라운드", "일러스트", "그림", "그려", "애니메이션", "스케치", "이미지생성"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-playground-remix",
            prompt: String(localized: "Remix this photo into an illustration with Image Playground"),
            siriHint: String(localized: "\"Create artwork with Image Playground in Studio\""),
            keywords: ["playground", "remix", "illustration", "animation", "sketch", "style", "artwork", "redraw", "플레이그라운드", "재창작", "일러스트", "애니메이션", "스케치", "스타일변환"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-content-tagging",
            prompt: String(localized: "Extract semantic topics and search tags with Apple Intelligence"),
            siriHint: String(localized: "\"Extract topics and tags in Studio\""),
            keywords: ["tag", "tags", "tagging", "topic", "topics", "keyword", "keywords", "category", "classify", "spotlight", "finder", "hashtag", "태그", "해시태그", "주제", "키워드", "분류", "자동태그"],
            requirement: .anyFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-separate-subjects",
            prompt: String(localized: "Separate each foreground subject into individual transparent PNGs"),
            siriHint: String(localized: "\"Separate photo subjects with Vision in Studio\""),
            keywords: ["separate", "subjects", "individual", "cutout", "instance", "mask", "objects", "png", "transparent", "vision", "피사체", "개별분리", "개별누끼", "오브젝트", "분리", "누끼", "투명"],
            requirement: .image,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-loudness-spectrum",
            prompt: String(localized: "Analyze LUFS loudness, True Peak, and 3-band frequency spectrum"),
            siriHint: String(localized: "\"Analyze audio loudness and spectrum in Studio\""),
            keywords: ["loudness", "lufs", "peak", "spectrum", "fft", "frequency", "bass", "treble", "clipping", "mastering", "youtube", "podcast", "라우드니스", "음량분석", "스펙트럼", "주파수", "피크", "클리핑", "마스터링"],
            requirement: .audioOrVideo,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-voice-clarity",
            prompt: String(localized: "Enhance spoken voice clarity and filter background rumble"),
            siriHint: String(localized: "\"Enhance voice clarity in Studio\""),
            keywords: ["voice", "clarity", "speech", "podcast", "clean", "denoise", "rumble", "enhance", "vocal", "음성", "목소리", "선명", "잡음", "노이즈", "보정", "팟캐스트", "녹음"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-trim-margins",
            prompt: String(localized: "Auto-trim uniform outer margins tightly around content"),
            siriHint: String(localized: "\"Auto-trim image margins in Studio\""),
            keywords: ["trim", "margin", "margins", "whitespace", "border", "crop", "tight", "screenshot", "logo", "여백", "테두리", "여백제거", "자동자르기", "스크린샷", "로고"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-quality-score",
            prompt: String(localized: "Score photo aesthetics, composition, and quality with Vision"),
            siriHint: String(localized: "\"Analyze photo quality with Vision in Studio\""),
            keywords: ["quality", "aesthetics", "score", "rate", "composition", "vision", "inspect", "blur", "사진품질", "점수", "미적", "구도", "평가", "분석"],
            requirement: .image,
            category: .intelligence
        ),
        // Video
        StudioSearchableSuggestion(
            id: "cat-vid-compress",
            prompt: String(localized: "Compress under 10 MB for easy sharing"),
            siriHint: String(localized: "\"Compress video under 10 MB with MyConverter\""),
            keywords: ["compress", "shrink", "small", "size", "mb", "10mb", "discord", "email", "kakao", "share", "mp4", "압축", "용량", "줄여", "줄이", "작게", "공유", "디스코드", "카톡", "이메일"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-jumpcut",
            prompt: String(localized: "Automatically cut silent pauses for tight jump-cuts"),
            siriHint: String(localized: "\"Remove silent pauses from video in Studio\""),
            keywords: ["jumpcut", "jump", "silence", "dead", "air", "pause", "cut", "youtube", "vlog", "점프컷", "무음", "묵음", "말없는", "컷편집", "자동편집", "유튜브", "브이로그"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-mp4",
            prompt: String(localized: "Convert video to compatible MP4"),
            siriHint: String(localized: "\"Convert video to MP4 with MyConverter\""),
            keywords: ["mp4", "mov", "mkv", "webm", "convert", "format", "remux", "변환", "포맷", "인코딩", "영상", "비디오", "동영상"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-gif",
            prompt: String(localized: "Convert video to an animated GIF"),
            siriHint: String(localized: "\"Create animated GIF with MyConverter\""),
            keywords: ["gif", "animated", "meme", "움짤", "지프", "애니메이션", "반복", "짤"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-reframe",
            prompt: String(localized: "Reframe to 9:16 vertical with blurred background"),
            siriHint: String(localized: "\"Reframe video to 9:16 in Studio\""),
            keywords: ["reframe", "9:16", "vertical", "shorts", "reels", "tiktok", "instagram", "aspect", "ratio", "세로", "쇼츠", "릴스", "틱톡", "인스타", "비율", "프레임"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-crop-fill",
            prompt: String(localized: "Center-crop video to fill 9:16 with zero borders"),
            siriHint: String(localized: "\"Crop video to 9:16 in Studio\""),
            keywords: ["crop", "9:16", "fill", "shorts", "reels", "full", "크롭", "채우", "여백없이", "세로"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-highlight",
            prompt: String(localized: "Extract a 10-second AI highlight clip"),
            siriHint: String(localized: "\"Extract AI video highlight with Studio\""),
            keywords: ["highlight", "clip", "best", "short", "ai", "teaser", "하이라이트", "클립", "요약영상", "핵심장면", "티저"],
            requirement: .video,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-scenes",
            prompt: String(localized: "Detect scene transitions and export chapter keyframes"),
            siriHint: String(localized: "\"Detect video scenes with Studio\""),
            keywords: ["scene", "scenes", "chapter", "chapters", "slide", "keyframe", "lecture", "장면", "전환", "챕터", "슬라이드", "키프레임", "강의"],
            requirement: .video,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-sub-burn",
            prompt: String(localized: "Generate subtitles and burn them onto the video"),
            siriHint: String(localized: "\"Burn subtitles into video with Studio\""),
            keywords: ["subtitle", "subtitles", "caption", "captions", "srt", "burn", "hardcode", "자막", "캡션", "입히", "넣어", "생성", "번인"],
            requirement: .video,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-extract-audio",
            prompt: String(localized: "Extract MP3 audio from the video"),
            siriHint: String(localized: "\"Extract MP3 audio with MyConverter\""),
            keywords: ["mp3", "m4a", "wav", "audio", "sound", "extract", "오디오", "소리", "음성", "음원", "추출", "분리"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-mute",
            prompt: String(localized: "Remove audio track (mute video)"),
            siriHint: String(localized: "\"Mute video in Studio\""),
            keywords: ["mute", "silent", "silence", "no audio", "remove audio", "음소거", "무음", "소리제거", "오디오제거"],
            requirement: .video,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-trim",
            prompt: String(localized: "Trim the first 10 seconds of this video"),
            siriHint: String(localized: "\"Trim video clip with MyConverter\""),
            keywords: ["trim", "cut", "clip", "slice", "start", "end", "자르", "컷", "구간", "편집"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-split-equal",
            prompt: String(localized: "Split this video into 3 equal-length clips"),
            siriHint: String(localized: "\"Split video into equal clips in Studio\""),
            keywords: ["split", "divide", "parts", "segments", "등분", "분할", "나누", "쪼개"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-speed",
            prompt: String(localized: "Speed up video playback to 2×"),
            siriHint: String(localized: "\"Change video speed with MyConverter\""),
            keywords: ["speed", "fast", "slow", "2x", "0.5x", "timelapse", "속도", "배속", "빠르게", "느리게", "슬로우", "타임랩스"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-fade",
            prompt: String(localized: "Add smooth fade-in and fade-out transitions"),
            siriHint: String(localized: "\"Add video fade in and out in Studio\""),
            keywords: ["fade", "fadein", "fadeout", "transition", "smooth", "페이드", "전환", "부드럽게"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-thumbnail",
            prompt: String(localized: "Pick the best thumbnail frame with Vision AI"),
            siriHint: String(localized: "\"Extract best video thumbnail with MyConverter\""),
            keywords: ["thumbnail", "frame", "cover", "capture", "screenshot", "youtube", "썸네일", "프레임", "캡처", "표지", "유튜브"],
            requirement: .video,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-storyboard",
            prompt: String(localized: "Build a 6-frame storyboard contact sheet"),
            siriHint: String(localized: "\"Create video storyboard in Studio\""),
            keywords: ["storyboard", "contact", "sheet", "frames", "grid", "스토리보드", "프레임모음", "시트"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-boomerang",
            prompt: String(localized: "Create a forward-and-reverse Boomerang loop"),
            siriHint: String(localized: "\"Create Boomerang video in Studio\""),
            keywords: ["boomerang", "loop", "reverse", "repeat", "instagram", "부메랑", "역재생", "반복", "루프", "인스타"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-rotate",
            prompt: String(localized: "Rotate video 90° clockwise"),
            siriHint: String(localized: "\"Rotate video in Studio\""),
            keywords: ["rotate", "rotation", "flip", "mirror", "90", "회전", "돌리", "반전", "좌우"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-merge",
            prompt: String(localized: "Merge all videos into a single MP4"),
            siriHint: String(localized: "\"Merge video clips with MyConverter\""),
            keywords: ["merge", "combine", "join", "concat", "합치", "병합", "이어", "하나로"],
            requirement: .multipleVideos,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-splitscreen",
            prompt: String(localized: "Create a side-by-side split-screen comparison video"),
            siriHint: String(localized: "\"Create split-screen video in Studio\""),
            keywords: ["split", "side", "compare", "pip", "picture", "분할", "비교", "나란히", "화면"],
            requirement: .multipleVideos,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-va-bgm",
            prompt: String(localized: "Mix this audio softly as background music"),
            siriHint: String(localized: "\"Mix background music into this video in Studio\""),
            keywords: ["bgm", "music", "mix", "background", "soundtrack", "배경음악", "브금", "믹싱", "음악"],
            requirement: .videoAndAudio,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vi-logo",
            prompt: String(localized: "Stamp this image as a corner logo on the video"),
            siriHint: String(localized: "\"Overlay logo on video in Studio\""),
            keywords: ["logo", "watermark", "overlay", "stamp", "brand", "로고", "워터마크", "오버레이", "브랜드"],
            requirement: .videoAndImage,
            category: .creative
        ),

        // Image
        StudioSearchableSuggestion(
            id: "cat-img-nobg",
            prompt: String(localized: "Remove the background as a transparent PNG"),
            siriHint: String(localized: "\"Remove image background with MyConverter\""),
            keywords: ["background", "remove", "transparent", "cutout", "png", "sticker", "배경", "누끼", "제거", "투명", "지워"],
            requirement: .image,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-upscale",
            prompt: String(localized: "Upscale 2× and denoise for sharper detail"),
            siriHint: String(localized: "\"Upscale and denoise image in Studio\""),
            keywords: ["upscale", "enhance", "denoise", "sharpen", "super", "resolution", "hd", "4k", "2x", "업스케일", "고화질", "화질", "선명", "노이즈", "복원"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-bokeh",
            prompt: String(localized: "Blur only the background for portrait depth"),
            siriHint: String(localized: "\"Blur photo background in Studio\""),
            keywords: ["blur", "bokeh", "portrait", "depth", "background", "dslr", "아웃포커싱", "흐리", "블러", "인물", "배경흐림"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-webp",
            prompt: String(localized: "Convert and optimize images to WebP"),
            siriHint: String(localized: "\"Convert images to WebP with MyConverter\""),
            keywords: ["webp", "jpg", "jpeg", "png", "heic", "avif", "convert", "optimize", "compress", "web", "변환", "압축", "최적화", "용량", "웹"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-resize",
            prompt: String(localized: "Resize and optimize image to 1080p"),
            siriHint: String(localized: "\"Resize images with MyConverter\""),
            keywords: ["resize", "scale", "resolution", "1080p", "4k", "dimensions", "크기", "리사이즈", "해상도", "축소"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-ocr",
            prompt: String(localized: "Extract all visible text and summarize it"),
            siriHint: String(localized: "\"Extract text from this image with MyConverter\""),
            keywords: ["ocr", "text", "extract", "read", "summarize", "receipt", "텍스트", "글자", "문자", "추출", "요약", "읽어", "영수증"],
            requirement: .image,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-table-csv",
            prompt: String(localized: "Extract table from this image into a CSV spreadsheet"),
            siriHint: String(localized: "\"Extract table to CSV with Studio\""),
            keywords: ["table", "csv", "excel", "spreadsheet", "ocr", "표", "엑셀", "스프레드시트", "추출"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-scan",
            prompt: String(localized: "Auto-scan and perspective-straighten this document"),
            siriHint: String(localized: "\"Scan document photo in Studio\""),
            keywords: ["scan", "document", "deskew", "straighten", "perspective", "receipt", "whiteboard", "스캔", "문서", "보정", "수평", "영수증", "화이트보드"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-horizon",
            prompt: String(localized: "Auto-level tilted horizon with Vision"),
            siriHint: String(localized: "\"Straighten photo horizon in Studio\""),
            keywords: ["horizon", "level", "straighten", "tilt", "수평", "기울기", "똑바로", "보정"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-privacy",
            prompt: String(localized: "Blur faces and redact sensitive text for privacy"),
            siriHint: String(localized: "\"Blur faces in photo with Studio\""),
            keywords: ["face", "faces", "mosaic", "blur", "redact", "privacy", "censor", "얼굴", "모자이크", "가려", "개인정보", "블러"],
            requirement: .image,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-img-exif",
            prompt: String(localized: "Scrub GPS location & EXIF metadata for privacy"),
            siriHint: String(localized: "\"Strip image metadata with MyConverter\""),
            keywords: ["exif", "gps", "location", "metadata", "privacy", "strip", "scrub", "위치", "메타데이터", "개인정보", "제거"],
            requirement: .image,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-img-exif-inspect",
            prompt: String(localized: "Inspect camera EXIF, lens, exposure, and GPS details"),
            siriHint: String(localized: "\"Inspect photo EXIF metadata in Studio\""),
            keywords: ["exif", "camera", "lens", "iso", "aperture", "shutter", "gps", "location", "metadata", "info", "카메라", "렌즈", "조리개", "셔터", "촬영정보", "메타데이터", "위치확인"],
            requirement: .image,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-crop",
            prompt: String(localized: "Smart-crop around the main subject to 1:1 square"),
            siriHint: String(localized: "\"Smart crop image with MyConverter\""),
            keywords: ["crop", "square", "1:1", "aspect", "ratio", "instagram", "자르", "크롭", "정사각형", "비율", "인스타"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-filter",
            prompt: String(localized: "Apply a 35mm vintage film look with grain"),
            siriHint: String(localized: "\"Apply vintage film look in Studio\""),
            keywords: ["filter", "bw", "mono", "black", "white", "vintage", "film", "sepia", "vivid", "enhance", "duotone", "필터", "흑백", "빈티지", "필름", "보정", "색감"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-art",
            prompt: String(localized: "Convert photo into comic art, pixel art, or line sketch"),
            siriHint: String(localized: "\"Apply artistic effect to image in Studio\""),
            keywords: ["comic", "pixel", "sketch", "coloring", "lineart", "tiltshift", "duotone", "만화", "픽셀", "스케치", "컬러링", "미니어처", "듀오톤"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-rotate",
            prompt: String(localized: "Rotate image 90° clockwise"),
            siriHint: String(localized: "\"Rotate image in Studio\""),
            keywords: ["rotate", "flip", "mirror", "90", "회전", "돌리", "반전", "좌우"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-watermark",
            prompt: String(localized: "Add a clean watermark to the image"),
            siriHint: String(localized: "\"Watermark image in Studio\""),
            keywords: ["watermark", "stamp", "copyright", "proof", "워터마크", "저작권", "스탬프"],
            requirement: .image,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-img-sticker",
            prompt: String(localized: "Create a white-bordered die-cut sticker PNG"),
            siriHint: String(localized: "\"Create sticker PNG in Studio\""),
            keywords: ["sticker", "die-cut", "border", "avatar", "circle", "profile", "스티커", "프로필", "아바타", "테두리", "카카오톡"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-idphoto",
            prompt: String(localized: "Create a printable 4×6-inch 6-up ID/passport photo sheet"),
            siriHint: String(localized: "\"Create ID photo sheet in Studio\""),
            keywords: ["passport", "id", "photo", "print", "sheet", "증명사진", "여권사진", "인화", "인쇄"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-iconset",
            prompt: String(localized: "Generate a multi-size App Icon & Favicon PNG ZIP"),
            siriHint: String(localized: "\"Create app icon set in Studio\""),
            keywords: ["icon", "appicon", "favicon", "1024", "xcode", "아이콘", "앱아이콘", "파비콘"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-mockup",
            prompt: String(localized: "Frame this screenshot in a clean presentation mockup"),
            siriHint: String(localized: "\"Create screenshot mockup in Studio\""),
            keywords: ["mockup", "frame", "polaroid", "screenshot", "notion", "blog", "목업", "프레임", "폴라로이드", "스크린샷", "노션", "블로그"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-palette",
            prompt: String(localized: "Extract the dominant color palette with HEX codes"),
            siriHint: String(localized: "\"Extract color palette in Studio\""),
            keywords: ["color", "palette", "hex", "swatch", "design", "색상", "팔레트", "컬러", "디자인"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-card",
            prompt: String(localized: "Scan business card into an Apple Contacts (.vcf) card"),
            siriHint: String(localized: "\"Scan business card with Studio\""),
            keywords: ["business", "card", "contact", "vcard", "vcf", "명함", "연락처"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-calendar",
            prompt: String(localized: "Extract event details into an Apple Calendar (.ics) invite"),
            siriHint: String(localized: "\"Extract calendar event with Studio\""),
            keywords: ["calendar", "event", "ics", "poster", "ticket", "schedule", "캘린더", "일정", "포스터", "티켓", "초대장"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-signature",
            prompt: String(localized: "Extract handwritten signature as a transparent PNG"),
            siriHint: String(localized: "\"Extract transparent signature with Studio\""),
            keywords: ["signature", "sign", "transparent", "contract", "서명", "사인", "투명", "계약서"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-pdf",
            prompt: String(localized: "Combine these images into a single PDF"),
            siriHint: String(localized: "\"Combine photos into a PDF with MyConverter\""),
            keywords: ["pdf", "combine", "merge", "document", "합치", "병합", "문서", "피디에프"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-collage",
            prompt: String(localized: "Make a photo collage from these images"),
            siriHint: String(localized: "\"Make a photo collage in Studio\""),
            keywords: ["collage", "grid", "stitch", "compare", "before", "after", "콜라주", "그리드", "이어붙이", "비교"],
            requirement: .multipleImages,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-slideshow",
            prompt: String(localized: "Turn these photos into a slideshow video"),
            siriHint: String(localized: "\"Create a photo slideshow video in Studio\""),
            keywords: ["slideshow", "video", "mp4", "gif", "슬라이드쇼", "영상", "동영상", "움짤"],
            requirement: .multipleImages,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-best",
            prompt: String(localized: "Pick the best photos and remove similar duplicates"),
            siriHint: String(localized: "\"Pick best photos in Studio\""),
            keywords: ["best", "pick", "similar", "duplicate", "rank", "burst", "베스트", "중복", "유사", "고르", "연사"],
            requirement: .multipleImages,
            category: .intelligence
        ),

        // Audio & Speech
        StudioSearchableSuggestion(
            id: "cat-aud-transcribe",
            prompt: String(localized: "Transcribe speech and turn into structured meeting notes"),
            siriHint: String(localized: "\"Create meeting notes with Studio\""),
            keywords: ["transcribe", "transcript", "speech", "notes", "meeting", "summarize", "text", "전사", "받아쓰기", "회의록", "회의", "요약", "텍스트", "음성"],
            requirement: .audioOrVideo,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-sound",
            prompt: String(localized: "Detect and timestamp sound events with SoundAnalysis"),
            siriHint: String(localized: "\"Classify audio sounds with Studio\""),
            keywords: ["sound", "classify", "detect", "applause", "music", "events", "소리", "음향", "분류", "박수", "음악감지"],
            requirement: .audioOrVideo,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-clean",
            prompt: String(localized: "Trim silence and normalize audio loudness"),
            siriHint: String(localized: "\"Normalize audio loudness in Studio\""),
            keywords: ["normalize", "loudness", "volume", "silence", "trim", "clean", "podcast", "정규화", "음량", "볼륨", "무음", "묵음", "정리", "팟캐스트"],
            requirement: .audio,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-ringtone",
            prompt: String(localized: "Create a 30-second iPhone ringtone (.m4r)"),
            siriHint: String(localized: "\"Create iPhone ringtone in Studio\""),
            keywords: ["ringtone", "m4r", "iphone", "벨소리", "아이폰"],
            requirement: .audioOrVideo,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-waveform",
            prompt: String(localized: "Render a waveform poster MP4 video"),
            siriHint: String(localized: "\"Create waveform video in Studio\""),
            keywords: ["waveform", "visualizer", "poster", "video", "youtube", "파형", "웨이브", "영상", "유튜브"],
            requirement: .audio,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-convert",
            prompt: String(localized: "Convert audio to MP3 or lossless FLAC"),
            siriHint: String(localized: "\"Convert audio with MyConverter\""),
            keywords: ["mp3", "m4a", "wav", "flac", "aac", "opus", "convert", "audio", "변환", "오디오", "음원", "무손실"],
            requirement: .audio,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-merge",
            prompt: String(localized: "Merge all audio clips with a smooth crossfade"),
            siriHint: String(localized: "\"Merge audio clips in Studio\""),
            keywords: ["merge", "crossfade", "combine", "join", "dj", "합치", "병합", "크로스페이드", "이어"],
            requirement: .multipleAudio,
            category: .creative
        ),

        // PDF
        StudioSearchableSuggestion(
            id: "cat-pdf-searchable",
            prompt: String(localized: "Make this scanned PDF text-searchable with Vision OCR"),
            siriHint: String(localized: "\"Make scanned PDF searchable with Studio\""),
            keywords: ["searchable", "ocr", "scan", "scanned", "selectable", "pdf", "검색", "스캔", "텍스트레이어", "복사가능"],
            requirement: .pdf,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-summarize",
            prompt: String(localized: "Summarize the key points of this PDF"),
            siriHint: String(localized: "\"Summarize this PDF in Studio\""),
            keywords: ["summarize", "summary", "key", "points", "extract", "text", "report", "요약", "핵심", "정리", "텍스트", "추출", "보고서"],
            requirement: .pdf,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-compress",
            prompt: String(localized: "Compress this PDF to reduce file size"),
            siriHint: String(localized: "\"Compress this PDF\""),
            keywords: ["compress", "shrink", "small", "size", "reduce", "email", "압축", "용량", "줄여", "작게", "이메일"],
            requirement: .pdf,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-images",
            prompt: String(localized: "Convert every page of this PDF to PNG images"),
            siriHint: String(localized: "\"Convert PDF pages to PNG images\""),
            keywords: ["png", "jpg", "image", "images", "render", "pages", "이미지", "사진", "변환", "페이지"],
            requirement: .pdf,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-darkmode",
            prompt: String(localized: "Convert this PDF into eye-friendly Dark Mode"),
            siriHint: String(localized: "\"Convert PDF to Dark Mode in Studio\""),
            keywords: ["dark", "night", "invert", "mode", "eye", "다크", "다크모드", "어둡", "야간", "반전"],
            requirement: .pdf,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-slides",
            prompt: String(localized: "Turn this PDF into a 5-slide 16:9 presentation deck"),
            siriHint: String(localized: "\"Create slide deck with Studio\""),
            keywords: ["slide", "slides", "presentation", "deck", "ppt", "keynote", "슬라이드", "발표", "프레젠테이션", "피피티"],
            requirement: .pdf,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-flashcards",
            prompt: String(localized: "Create printable Q&A study flashcards from this PDF"),
            siriHint: String(localized: "\"Create flashcards PDF with Studio\""),
            keywords: ["flashcards", "study", "quiz", "exam", "review", "플래시카드", "공부", "시험", "퀴즈", "암기", "과제"],
            requirement: .pdf,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-highlight",
            prompt: String(localized: "Highlight key terms in yellow across every PDF page"),
            siriHint: String(localized: "\"Highlight keywords in PDF with Studio\""),
            keywords: ["highlight", "keyword", "annotate", "mark", "yellow", "형광펜", "하이라이트", "강조", "키워드"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-handout",
            prompt: String(localized: "Arrange into a compact 2-up landscape handout PDF"),
            siriHint: String(localized: "\"Create 2-up handout PDF in Studio\""),
            keywords: ["handout", "2up", "print", "landscape", "compact", "유인물", "인쇄", "모아찍기", "2쪽"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-split",
            prompt: String(localized: "Split this PDF into separate pages"),
            siriHint: String(localized: "\"Split PDF in Studio\""),
            keywords: ["split", "extract", "page", "pages", "분할", "나누", "페이지", "추출"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-lock",
            prompt: String(localized: "Password-protect this PDF or scrub metadata"),
            siriHint: String(localized: "\"Lock PDF in Studio\""),
            keywords: ["lock", "password", "encrypt", "unlock", "decrypt", "privacy", "metadata", "잠금", "암호", "비밀번호", "해제", "보안", "메타데이터"],
            requirement: .pdf,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-watermark",
            prompt: String(localized: "Add page numbers or a watermark to every page"),
            siriHint: String(localized: "\"Add PDF watermark or page numbers in Studio\""),
            keywords: ["watermark", "number", "numbers", "header", "footer", "cover", "워터마크", "페이지번호", "쪽번호", "머리글", "바닥글", "표지"],
            requirement: .pdf,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-merge",
            prompt: String(localized: "Merge all PDFs into a single PDF"),
            siriHint: String(localized: "\"Merge these PDFs into one\""),
            keywords: ["merge", "combine", "join", "합치", "병합", "하나로"],
            requirement: .multiplePDFs,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pi-sign",
            prompt: String(localized: "Extract the signature and sign the last page of this PDF"),
            siriHint: String(localized: "\"Sign PDF with Studio\""),
            keywords: ["sign", "signature", "contract", "서명", "사인", "계약서"],
            requirement: .pdfAndImage,
            category: .workflow
        ),

        // Text / Subtitle / Structured Data
        StudioSearchableSuggestion(
            id: "cat-txt-translate",
            prompt: String(localized: "Translate this document naturally into Korean"),
            siriHint: String(localized: "\"Translate this file in Studio\""),
            keywords: ["translate", "korean", "english", "japanese", "language", "번역", "한국어", "영어", "일본어"],
            requirement: .text,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-summarize",
            prompt: String(localized: "Summarize key points and save as a PDF report"),
            siriHint: String(localized: "\"Summarize this file in Studio\""),
            keywords: ["summarize", "summary", "report", "pdf", "markdown", "html", "요약", "정리", "리포트", "보고서"],
            requirement: .text,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-chart",
            prompt: String(localized: "Visualize this data as a clean bar chart PNG"),
            siriHint: String(localized: "\"Create data chart in Studio\""),
            keywords: ["chart", "graph", "pie", "line", "csv", "json", "table", "visualize", "analyze", "차트", "그래프", "시각화", "분석", "표", "통계"],
            requirement: .text,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-sub-sync",
            prompt: String(localized: "Shift subtitle timing by +1.0 second to fix sync"),
            siriHint: String(localized: "\"Shift subtitle timing in Studio\""),
            keywords: ["sync", "shift", "offset", "srt", "vtt", "subtitle", "싱크", "자막", "밀어", "당겨", "타이밍"],
            requirement: .text,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-mindmap",
            prompt: String(localized: "Visualize the key concepts as a mind map PNG"),
            siriHint: String(localized: "\"Create mind map with Studio\""),
            keywords: ["mindmap", "mind", "map", "diagram", "timeline", "roadmap", "마인드맵", "다이어그램", "도식", "타임라인", "로드맵"],
            requirement: .text,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-carousel",
            prompt: String(localized: "Turn this into a 5-slide 4:5 Instagram carousel"),
            siriHint: String(localized: "\"Create social carousel with Studio\""),
            keywords: ["carousel", "instagram", "linkedin", "cardnews", "social", "카드뉴스", "인스타", "캐러셀"],
            requirement: .text,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-voiceover",
            prompt: String(localized: "Synthesize spoken voiceover audio (.m4a) from this text"),
            siriHint: String(localized: "\"Generate voiceover audio in Studio\""),
            keywords: ["tts", "voiceover", "speech", "audio", "narration", "read", "나레이션", "음성합성", "읽어줘", "오디오북"],
            requirement: .text,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-compare",
            prompt: String(localized: "Compare these documents and highlight differences"),
            siriHint: String(localized: "\"Compare text documents in Studio\""),
            keywords: ["compare", "diff", "difference", "merge", "비교", "차이", "병합", "합치"],
            requirement: .multipleText,
            category: .intelligence
        ),

        // ZIP & General Files
        StudioSearchableSuggestion(
            id: "cat-zip-extract",
            prompt: String(localized: "Extract all files from this ZIP archive"),
            siriHint: String(localized: "\"Extract this ZIP archive in Studio\""),
            keywords: ["zip", "unzip", "extract", "archive", "압축풀기", "해제", "풀어"],
            requirement: .zip,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-any-zip",
            prompt: String(localized: "Bundle all attached files into a single ZIP archive"),
            siriHint: String(localized: "\"Create ZIP archive in Studio\""),
            keywords: ["zip", "archive", "bundle", "package", "압축", "묶어", "집파일"],
            requirement: .anyFile,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-any-inspect",
            prompt: String(localized: "Inspect file details, codecs, and SHA-256 checksums"),
            siriHint: String(localized: "\"Inspect media batch summary with MyConverter\""),
            keywords: ["inspect", "info", "metadata", "codec", "checksum", "sha256", "hash", "정보", "검사", "코덱", "해시", "체크섬"],
            requirement: .anyFile,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-any-rename",
            prompt: String(localized: "Batch rename files with clean sequential numbering"),
            siriHint: String(localized: "\"Batch rename files in Studio\""),
            keywords: ["rename", "name", "numbering", "slug", "이름", "리네임", "번호"],
            requirement: .multipleFiles,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-any-qr",
            prompt: String(localized: "Generate a high-resolution QR code PNG"),
            siriHint: String(localized: "\"Generate QR code in Studio\""),
            keywords: ["qr", "qrcode", "barcode", "wifi", "link", "큐알", "바코드", "와이파이", "링크"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-any-poster",
            prompt: String(localized: "Design a gradient typography poster or quote card PNG"),
            siriHint: String(localized: "\"Create poster card in Studio\""),
            keywords: ["poster", "quote", "banner", "cover", "card", "포스터", "명언", "배너", "카드"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-privacy-shield",
            prompt: String(localized: "Make photo privacy-safe: mosaic faces, redact text, and scrub GPS"),
            siriHint: String(localized: "\"Make photos privacy-safe with Studio\""),
            keywords: ["privacy", "safe", "shield", "share", "face", "mosaic", "redact", "gps", "exif", "개인정보", "안전공유", "프라이버시", "모자이크", "위치제거", "보호"],
            requirement: .image,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-img-pro-enhance",
            prompt: String(localized: "Auto-level horizon and pro-enhance color & clarity"),
            siriHint: String(localized: "\"Auto-level and enhance photos with Studio\""),
            keywords: ["enhance", "pro", "auto", "level", "horizon", "straighten", "color", "exposure", "clarity", "fix", "보정", "프로보정", "자동보정", "수평", "색감", "선명", "노출"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-any-smart-rename",
            prompt: String(localized: "Auto-rename files using capture date and Vision AI content"),
            siriHint: String(localized: "\"Smart auto-rename files with Studio\""),
            keywords: ["rename", "smart", "auto", "organize", "date", "exif", "vision", "이름", "파일명", "자동정리", "스마트", "촬영일", "날짜"],
            requirement: .anyFile,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-any-planner",
            prompt: String(localized: "Create a printable checklist, invoice, or weekly planner PDF"),
            siriHint: String(localized: "\"Create checklist PDF with Studio\""),
            keywords: ["checklist", "planner", "invoice", "certificate", "resume", "체크리스트", "플래너", "견적서", "수료증", "이력서"],
            requirement: .fileFreeOrAny,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-any-wifi-qr",
            prompt: String(localized: "Create a printable Wi-Fi guest QR code card PNG"),
            siriHint: String(localized: "\"Create Wi-Fi QR card in Studio\""),
            keywords: ["wifi", "guest", "qr", "password", "network", "와이파이", "비밀번호", "큐알", "게스트"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-any-flashcards",
            prompt: String(localized: "Generate printable Q&A study flashcards PDF on any topic"),
            siriHint: String(localized: "\"Create flashcards PDF with Studio\""),
            keywords: ["flashcards", "study", "quiz", "exam", "memorize", "플래시카드", "공부", "시험", "퀴즈", "암기"],
            requirement: .fileFreeOrAny,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-any-mindmap",
            prompt: String(localized: "Visualize any topic as a radial mind map or timeline PNG"),
            siriHint: String(localized: "\"Create mind map with Studio\""),
            keywords: ["mindmap", "timeline", "roadmap", "diagram", "brainstorm", "마인드맵", "타임라인", "로드맵", "다이어그램"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-anim-frames",
            prompt: String(localized: "Extract key frames from this animated image as PNGs"),
            siriHint: String(localized: "\"Extract animated image frames in Studio\""),
            keywords: ["gif", "webp", "apng", "animated", "frames", "extract", "split", "png", "움짤", "프레임", "추출", "분해", "애니메이션"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-redact",
            prompt: String(localized: "Redact emails, phone numbers, and personal info safely"),
            siriHint: String(localized: "\"Redact sensitive info in Studio\""),
            keywords: ["redact", "mask", "privacy", "anonymize", "email", "phone", "pii", "ssn", "개인정보", "마스킹", "가려", "익명화", "전화번호", "이메일"],
            requirement: .text,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-doc-metrics",
            prompt: String(localized: "Analyze word count, reading time, entities, and keywords"),
            siriHint: String(localized: "\"Analyze document metrics in Studio\""),
            keywords: ["words", "count", "reading", "time", "keywords", "entities", "metrics", "stats", "글자수", "단어수", "읽기시간", "키워드", "개체명", "문서분석", "통계"],
            requirement: .anyFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-any-voiceover",
            prompt: String(localized: "Synthesize spoken voiceover audio (.m4a) from text"),
            siriHint: String(localized: "\"Synthesize voiceover audio in Studio\""),
            keywords: ["tts", "voiceover", "speech", "narration", "audio", "음성합성", "나레이션", "읽어줘"],
            requirement: .fileFreeOrAny,
            category: .conversion
        ),
        // Expanded Video Pool
        StudioSearchableSuggestion(
            id: "cat-vid-reverse",
            prompt: String(localized: "Reverse this video to play backwards"),
            siriHint: String(localized: "\"Reverse video in Studio\""),
            keywords: ["reverse", "backwards", "rewind", "역재생", "거꾸로", "되감기"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-slowmo",
            prompt: String(localized: "Slow down this video to smooth 0.5× slow-motion"),
            siriHint: String(localized: "\"Slow down video in Studio\""),
            keywords: ["slow", "slowmo", "0.5x", "cinematic", "느리게", "슬로우", "슬로모션", "감성"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-wav",
            prompt: String(localized: "Extract uncompressed lossless WAV audio from the video"),
            siriHint: String(localized: "\"Extract WAV audio with MyConverter\""),
            keywords: ["wav", "lossless", "uncompressed", "audio", "studio", "무손실", "음원", "추출"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-text-banner",
            prompt: String(localized: "Add a bold title banner text overlay on the video"),
            siriHint: String(localized: "\"Add text overlay on video in Studio\""),
            keywords: ["text", "title", "banner", "overlay", "caption", "텍스트", "제목", "문구", "배너", "오버레이"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-pip",
            prompt: String(localized: "Overlay the second video as Picture-in-Picture"),
            siriHint: String(localized: "\"Create Picture-in-Picture video in Studio\""),
            keywords: ["pip", "picture", "reaction", "overlay", "two", "리액션", "화면속화면", "겹치기"],
            requirement: .multipleVideos,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-4k-1080p",
            prompt: String(localized: "Optimize 4K video to crisp 1080p MP4"),
            siriHint: String(localized: "\"Resize video to 1080p with MyConverter\""),
            keywords: ["4k", "1080p", "fhd", "downscale", "resize", "mp4", "해상도", "줄이", "변환", "최적화"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-frames-png",
            prompt: String(localized: "Extract 6 evenly spaced key frames as PNGs"),
            siriHint: String(localized: "\"Extract video frames in Studio\""),
            keywords: ["frames", "screenshots", "capture", "png", "stills", "프레임", "캡처", "장면", "스틸컷"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-loop",
            prompt: String(localized: "Loop this video 3× seamlessly into one MP4"),
            siriHint: String(localized: "\"Loop video in Studio\""),
            keywords: ["loop", "repeat", "3x", "seamless", "반복", "루프", "이어붙이"],
            requirement: .video,
            category: .creative
        ),
        // Expanded Image Pool
        StudioSearchableSuggestion(
            id: "cat-img-date-stamp",
            prompt: String(localized: "Stamp a retro 35mm film camera date in the corner"),
            siriHint: String(localized: "\"Stamp retro film date on photo in Studio\""),
            keywords: ["date", "stamp", "film", "retro", "90s", "exif", "camera", "날짜", "스탬프", "필름", "레트로", "감성", "촬영일"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-rounded",
            prompt: String(localized: "Clip smooth rounded corners with transparent background"),
            siriHint: String(localized: "\"Round image corners in Studio\""),
            keywords: ["rounded", "corners", "radius", "card", "ui", "png", "둥근", "모서리", "라운드", "카드"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-border",
            prompt: String(localized: "Add a clean minimalist white gallery border frame"),
            siriHint: String(localized: "\"Add border frame to photo in Studio\""),
            keywords: ["border", "frame", "mat", "white", "gallery", "instagram", "테두리", "여백", "액자", "프레임", "인스타"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-solid-bg",
            prompt: String(localized: "Replace background with a clean studio white backdrop"),
            siriHint: String(localized: "\"Replace image background color in Studio\""),
            keywords: ["white", "background", "studio", "product", "id", "blue", "흰배경", "배경색", "스튜디오", "증명사진", "상품"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-carousel-3",
            prompt: String(localized: "Split this image into a 3-slide Instagram carousel"),
            siriHint: String(localized: "\"Split image into carousel tiles in Studio\""),
            keywords: ["split", "carousel", "panorama", "3x1", "instagram", "tiles", "분할", "파노라마", "캐러셀", "인스타", "3분할"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-grid-3x3",
            prompt: String(localized: "Split this image into a 3×3 Instagram profile grid"),
            siriHint: String(localized: "\"Split image into 3x3 grid in Studio\""),
            keywords: ["grid", "3x3", "9", "tiles", "instagram", "profile", "그리드", "9분할", "바둑판", "인스타"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-yt-thumb",
            prompt: String(localized: "Design a bold YouTube cover thumbnail with title text"),
            siriHint: String(localized: "\"Create YouTube thumbnail in Studio\""),
            keywords: ["youtube", "thumbnail", "cover", "title", "reels", "유튜브", "썸네일", "표지", "제목"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-tiled-wm",
            prompt: String(localized: "Tile a diagonal SAMPLE proof watermark across the photo"),
            siriHint: String(localized: "\"Add diagonal proof watermark in Studio\""),
            keywords: ["tiled", "diagonal", "proof", "sample", "watermark", "copyright", "대각선", "워터마크", "샘플", "저작권", "도용방지"],
            requirement: .image,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-img-polaroid",
            prompt: String(localized: "Frame this photo as a vintage Polaroid print card"),
            siriHint: String(localized: "\"Create Polaroid frame in Studio\""),
            keywords: ["polaroid", "instant", "print", "caption", "retro", "폴라로이드", "인화", "감성", "액자"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-base64",
            prompt: String(localized: "Encode this image as a Base64 Data URI for HTML/CSS"),
            siriHint: String(localized: "\"Encode image as Base64 in Studio\""),
            keywords: ["base64", "datauri", "html", "css", "encode", "web", "인코딩", "개발", "웹"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-stitch",
            prompt: String(localized: "Stitch these images vertically into one long strip"),
            siriHint: String(localized: "\"Stitch images vertically in Studio\""),
            keywords: ["stitch", "vertical", "long", "webtoon", "scroll", "이어붙이", "세로", "길게", "스크롤", "합치"],
            requirement: .multipleImages,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-before-after",
            prompt: String(localized: "Create a side-by-side before & after comparison image"),
            siriHint: String(localized: "\"Create before and after comparison in Studio\""),
            keywords: ["before", "after", "compare", "side", "비교", "전후", "나란히"],
            requirement: .multipleImages,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-contact-pdf",
            prompt: String(localized: "Create a printable 2×2 photo contact sheet PDF"),
            siriHint: String(localized: "\"Create photo contact sheet PDF in Studio\""),
            keywords: ["contact", "sheet", "2x2", "print", "album", "pdf", "밀착인화", "앨범", "인쇄", "모아찍기"],
            requirement: .multipleImages,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-gif-anim",
            prompt: String(localized: "Turn these photos into a smooth animated GIF"),
            siriHint: String(localized: "\"Create animated GIF from images in Studio\""),
            keywords: ["gif", "animated", "stopmotion", "timelapse", "움짤", "스톱모션", "타임랩스"],
            requirement: .multipleImages,
            category: .conversion
        ),
        // Expanded Audio Pool
        StudioSearchableSuggestion(
            id: "cat-aud-loop",
            prompt: String(localized: "Loop this audio clip 3× seamlessly"),
            siriHint: String(localized: "\"Loop audio in Studio\""),
            keywords: ["loop", "repeat", "3x", "bgm", "반복", "루프", "이어붙이"],
            requirement: .audio,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-split",
            prompt: String(localized: "Split this audio into 3 equal-length clips"),
            siriHint: String(localized: "\"Split audio in Studio\""),
            keywords: ["split", "divide", "parts", "chapters", "등분", "분할", "나누"],
            requirement: .audio,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-speed",
            prompt: String(localized: "Speed up this audio to 1.5× for faster listening"),
            siriHint: String(localized: "\"Change audio speed in Studio\""),
            keywords: ["speed", "1.5x", "2x", "fast", "podcast", "lecture", "배속", "빠르게", "속도", "강의"],
            requirement: .audio,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-waveform-png",
            prompt: String(localized: "Render a high-res audio waveform artwork PNG"),
            siriHint: String(localized: "\"Render audio waveform PNG in Studio\""),
            keywords: ["waveform", "png", "art", "image", "poster", "파형", "이미지", "아트워크"],
            requirement: .audio,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-fade",
            prompt: String(localized: "Add smooth fade-in and fade-out to this audio"),
            siriHint: String(localized: "\"Add audio fade in and out in Studio\""),
            keywords: ["fade", "smooth", "volume", "intro", "outro", "페이드", "부드럽게", "볼륨"],
            requirement: .audio,
            category: .creative
        ),
        // Expanded PDF Pool
        StudioSearchableSuggestion(
            id: "cat-pdf-cover",
            prompt: String(localized: "Add a clean styled title cover page to this PDF"),
            siriHint: String(localized: "\"Add PDF cover page in Studio\""),
            keywords: ["cover", "title", "front", "report", "표지", "제목", "보고서"],
            requirement: .pdf,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-reverse",
            prompt: String(localized: "Reverse the page order of this PDF"),
            siriHint: String(localized: "\"Reverse PDF page order in Studio\""),
            keywords: ["reverse", "order", "flip", "pages", "역순", "뒤집", "순서"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-inspect",
            prompt: String(localized: "Inspect PDF page count, dimensions, and metadata"),
            siriHint: String(localized: "\"Inspect PDF structure in Studio\""),
            keywords: ["inspect", "structure", "metadata", "pages", "size", "정보", "구조", "메타데이터", "확인"],
            requirement: .pdf,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-scrub-meta",
            prompt: String(localized: "Scrub hidden author & software metadata from this PDF"),
            siriHint: String(localized: "\"Scrub PDF metadata in Studio\""),
            keywords: ["scrub", "strip", "metadata", "author", "privacy", "메타데이터", "작성자", "개인정보", "제거"],
            requirement: .pdf,
            category: .privacy
        ),
        // Expanded Text / Sentiment / File-Free Creation Pool
        StudioSearchableSuggestion(
            id: "cat-doc-sentiment",
            prompt: String(localized: "Analyze overall tone and sentiment with Apple NaturalLanguage"),
            siriHint: String(localized: "\"Analyze document sentiment in Studio\""),
            keywords: ["sentiment", "tone", "mood", "positive", "negative", "review", "feedback", "감성", "감정", "어조", "톤", "리뷰", "피드백", "분석"],
            requirement: .anyFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-data-linechart",
            prompt: String(localized: "Visualize this trend data as a clean line chart PNG"),
            siriHint: String(localized: "\"Create line chart in Studio\""),
            keywords: ["line", "chart", "trend", "graph", "timeseries", "꺾은선", "추세", "그래프", "차트"],
            requirement: .text,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-data-piechart",
            prompt: String(localized: "Visualize category proportions as a donut chart PNG"),
            siriHint: String(localized: "\"Create pie chart in Studio\""),
            keywords: ["pie", "donut", "ratio", "share", "chart", "원형", "도넛", "비율", "차트"],
            requirement: .text,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-any-invoice",
            prompt: String(localized: "Create a clean, printable invoice PDF"),
            siriHint: String(localized: "\"Create invoice PDF in Studio\""),
            keywords: ["invoice", "bill", "quote", "receipt", "pdf", "견적서", "청구서", "인보이스"],
            requirement: .fileFreeOrAny,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-any-certificate",
            prompt: String(localized: "Design a formal printable certificate award PDF"),
            siriHint: String(localized: "\"Create certificate PDF in Studio\""),
            keywords: ["certificate", "award", "diploma", "pdf", "수료증", "상장", "인증서"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-any-resume",
            prompt: String(localized: "Create a clean single-page resume PDF"),
            siriHint: String(localized: "\"Create resume PDF in Studio\""),
            keywords: ["resume", "cv", "profile", "career", "pdf", "이력서", "프로필", "경력"],
            requirement: .fileFreeOrAny,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-any-barcode",
            prompt: String(localized: "Generate a crisp Code 128 barcode PNG"),
            siriHint: String(localized: "\"Generate barcode in Studio\""),
            keywords: ["barcode", "code128", "sku", "inventory", "바코드", "상품코드"],
            requirement: .fileFreeOrAny,
            category: .conversion
        ),
        // Additional Rich Bilingual Catalog Pool
        StudioSearchableSuggestion(
            id: "cat-img-duotone",
            prompt: String(localized: "Apply an editorial duotone artwork color grade"),
            siriHint: String(localized: "\"Apply duotone filter in Studio\""),
            keywords: ["duotone", "editorial", "art", "poster", "spotify", "듀오톤", "투톤", "포스터", "색감"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-pixel",
            prompt: String(localized: "Convert this photo into retro 8-bit pixel art PNG"),
            siriHint: String(localized: "\"Create pixel art in Studio\""),
            keywords: ["pixel", "8bit", "retro", "game", "dot", "픽셀", "도트", "레트로", "게임"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-sketch",
            prompt: String(localized: "Convert this photo into a coloring-book pencil sketch"),
            siriHint: String(localized: "\"Create pencil sketch in Studio\""),
            keywords: ["sketch", "pencil", "coloring", "lineart", "drawing", "스케치", "연필", "드로잉", "컬러링", "선화"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-tiltshift",
            prompt: String(localized: "Apply a miniature tilt-shift toy-camera blur effect"),
            siriHint: String(localized: "\"Apply tilt-shift effect in Studio\""),
            keywords: ["tiltshift", "miniature", "toy", "blur", "depth", "미니어처", "틸트시프트", "장난감"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-bw",
            prompt: String(localized: "Apply a classic high-contrast black & white look"),
            siriHint: String(localized: "\"Convert photo to black and white in Studio\""),
            keywords: ["black", "white", "bw", "mono", "monochrome", "grayscale", "흑백", "모노", "무채색"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-avif",
            prompt: String(localized: "Convert and compress images to ultra-compact AVIF"),
            siriHint: String(localized: "\"Convert images to AVIF with MyConverter\""),
            keywords: ["avif", "compact", "web", "compress", "nextgen", "압축", "초경량", "웹"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-jpeg",
            prompt: String(localized: "Convert HEIC or PNG photos to universal JPEG"),
            siriHint: String(localized: "\"Convert images to JPEG with MyConverter\""),
            keywords: ["jpg", "jpeg", "heic", "compatible", "universal", "변환", "호환", "제이펙"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-remux",
            prompt: String(localized: "Losslessly remux video container to MP4 without re-encoding"),
            siriHint: String(localized: "\"Remux video to MP4 with MyConverter\""),
            keywords: ["remux", "lossless", "fast", "mkv", "mov", "mp4", "리먹싱", "무손실", "빠르게", "컨테이너"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-webm",
            prompt: String(localized: "Convert video to lightweight WebM for web embedding"),
            siriHint: String(localized: "\"Convert video to WebM with MyConverter\""),
            keywords: ["webm", "web", "html", "lightweight", "웹", "경량", "변환"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-square",
            prompt: String(localized: "Reframe video to 1:1 square with blurred background"),
            siriHint: String(localized: "\"Reframe video to 1:1 in Studio\""),
            keywords: ["1:1", "square", "reframe", "instagram", "feed", "정사각형", "인스타", "피드"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-169",
            prompt: String(localized: "Reframe vertical video to 16:9 widescreen with blur"),
            siriHint: String(localized: "\"Reframe video to 16:9 in Studio\""),
            keywords: ["16:9", "widescreen", "landscape", "youtube", "가로", "와이드", "유튜브"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-bw",
            prompt: String(localized: "Apply a classic black & white cinema filter to this video"),
            siriHint: String(localized: "\"Apply black and white filter to video in Studio\""),
            keywords: ["bw", "black", "white", "mono", "cinema", "filter", "흑백", "필터", "영화"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-frame-5s",
            prompt: String(localized: "Capture a crisp PNG still frame at 5 seconds"),
            siriHint: String(localized: "\"Capture video frame at 5 seconds in Studio\""),
            keywords: ["capture", "frame", "still", "5s", "png", "캡처", "장면", "스틸컷", "5초"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-mp3",
            prompt: String(localized: "Convert audio to universally compatible MP3"),
            siriHint: String(localized: "\"Convert audio to MP3 with MyConverter\""),
            keywords: ["mp3", "compatible", "universal", "convert", "변환", "호환", "음원"],
            requirement: .audio,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-m4a",
            prompt: String(localized: "Convert audio to crisp Apple M4A (AAC)"),
            siriHint: String(localized: "\"Convert audio to M4A with MyConverter\""),
            keywords: ["m4a", "aac", "apple", "iphone", "convert", "변환", "아이폰", "애플"],
            requirement: .audio,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-trim-15",
            prompt: String(localized: "Trim the first 15 seconds of this audio clip"),
            siriHint: String(localized: "\"Trim audio in Studio\""),
            keywords: ["trim", "cut", "15s", "clip", "intro", "자르", "구간", "15초"],
            requirement: .audio,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-header-footer",
            prompt: String(localized: "Add custom header and footer text to every PDF page"),
            siriHint: String(localized: "\"Add PDF header and footer in Studio\""),
            keywords: ["header", "footer", "title", "page", "머리글", "바닥글", "문서"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-extract-1-3",
            prompt: String(localized: "Extract pages 1 to 3 into a new PDF"),
            siriHint: String(localized: "\"Extract PDF pages in Studio\""),
            keywords: ["extract", "pages", "range", "subset", "페이지", "추출", "일부"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-any-weekly-planner",
            prompt: String(localized: "Create a clean printable weekly planner PDF"),
            siriHint: String(localized: "\"Create weekly planner PDF in Studio\""),
            keywords: ["weekly", "planner", "schedule", "calendar", "pdf", "주간", "플래너", "계획표", "일정표"],
            requirement: .fileFreeOrAny,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-any-comparison-matrix",
            prompt: String(localized: "Create a visual side-by-side comparison matrix PNG"),
            siriHint: String(localized: "\"Create comparison matrix in Studio\""),
            keywords: ["compare", "matrix", "pros", "cons", "table", "비교표", "장단점", "매트릭스"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-any-quote-card",
            prompt: String(localized: "Design a minimalist typography quote card PNG"),
            siriHint: String(localized: "\"Create quote card in Studio\""),
            keywords: ["quote", "typography", "card", "social", "명언", "글귀", "카드", "타이포"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-any-multi-qr",
            prompt: String(localized: "Generate a multi-link QR code contact card PNG"),
            siriHint: String(localized: "\"Create multi-link QR card in Studio\""),
            keywords: ["qr", "links", "bio", "portfolio", "card", "링크", "큐알", "포트폴리오", "명함"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        // Expanded Corpus — Rich Video Workflows
        StudioSearchableSuggestion(
            id: "cat-vid-discord-8mb",
            prompt: String(localized: "Compress video under 8 MB for Discord or messaging"),
            siriHint: String(localized: "\"Compress video under 8 MB with MyConverter\""),
            keywords: ["8mb", "discord", "kakao", "slack", "compress", "small", "디스코드", "카톡", "슬랙", "8메가", "초경량", "압축"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-720p",
            prompt: String(localized: "Downscale video to lightweight 720p MP4"),
            siriHint: String(localized: "\"Resize video to 720p with MyConverter\""),
            keywords: ["720p", "hd", "lightweight", "downscale", "resize", "small", "저용량", "해상도", "축소", "경량"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-45-feed",
            prompt: String(localized: "Reframe video to 4:5 portrait for Instagram feed"),
            siriHint: String(localized: "\"Reframe video to 4:5 in Studio\""),
            keywords: ["4:5", "portrait", "instagram", "feed", "reframe", "인스타", "피드", "세로", "리프레임", "비율"],
            requirement: .video,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-shorts-bundle",
            prompt: String(localized: "Cut silent pauses, reframe 9:16, and burn subtitles"),
            siriHint: String(localized: "\"Prepare vertical Shorts video in Studio\""),
            keywords: ["shorts", "reels", "tiktok", "jumpcut", "subtitle", "9:16", "쇼츠", "릴스", "틱톡", "원스톱", "자동편집", "자막"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-lecture-notes",
            prompt: String(localized: "Transcribe lecture video and create structured study notes"),
            siriHint: String(localized: "\"Create study notes from video in Studio\""),
            keywords: ["lecture", "study", "notes", "transcribe", "summarize", "class", "강의", "수업", "필기", "요약", "공부", "정리"],
            requirement: .video,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-srt-only",
            prompt: String(localized: "Generate timestamped SRT subtitle file from speech"),
            siriHint: String(localized: "\"Generate SRT subtitles with MyConverter\""),
            keywords: ["srt", "subtitle", "caption", "timestamp", "youtube", "자막파일", "자막생성", "타임스탬프", "유튜브"],
            requirement: .video,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-translate-sub",
            prompt: String(localized: "Generate subtitles, translate naturally, and save SRT"),
            siriHint: String(localized: "\"Translate video subtitles in Studio\""),
            keywords: ["translate", "subtitle", "bilingual", "english", "korean", "japanese", "자막번역", "번역", "영어자막", "한국어자막"],
            requirement: .video,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-30s-reel",
            prompt: String(localized: "Trim a crisp 30-second clip from the start"),
            siriHint: String(localized: "\"Trim 30-second video clip in Studio\""),
            keywords: ["30s", "30", "trim", "clip", "reels", "preview", "30초", "자르기", "미리보기", "클립"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-m4a-extract",
            prompt: String(localized: "Extract clean Apple M4A audio track from this video"),
            siriHint: String(localized: "\"Extract M4A audio with MyConverter\""),
            keywords: ["m4a", "aac", "audio", "extract", "apple", "오디오추출", "음성추출", "소리만"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-flip-horizontal",
            prompt: String(localized: "Mirror this video horizontally"),
            siriHint: String(localized: "\"Flip video horizontally in Studio\""),
            keywords: ["flip", "mirror", "horizontal", "selfie", "좌우반전", "거울모드", "뒤집기", "셀카"],
            requirement: .video,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-60fps-smooth",
            prompt: String(localized: "Convert video to crisp 30fps MP4 for universal playback"),
            siriHint: String(localized: "\"Convert video to 30fps MP4 in Studio\""),
            keywords: ["30fps", "60fps", "fps", "framerate", "compatible", "프레임", "호환", "변환"],
            requirement: .video,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-batch-reframe",
            prompt: String(localized: "Reframe all videos to 9:16 vertical for Shorts"),
            siriHint: String(localized: "\"Reframe videos to 9:16 in Studio\""),
            keywords: ["batch", "all", "reframe", "9:16", "shorts", "일괄", "모두", "세로", "쇼츠"],
            requirement: .multipleVideos,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-vid-batch-audio",
            prompt: String(localized: "Extract MP3 audio from every attached video"),
            siriHint: String(localized: "\"Extract MP3 audio from videos in Studio\""),
            keywords: ["batch", "all", "mp3", "audio", "extract", "일괄", "모두", "음원추출", "오디오"],
            requirement: .multipleVideos,
            category: .conversion
        ),
        // Expanded Corpus — Rich Image Workflows
        StudioSearchableSuggestion(
            id: "cat-img-circle-avatar",
            prompt: String(localized: "Crop into a clean circular profile avatar PNG"),
            siriHint: String(localized: "\"Create circular avatar PNG in Studio\""),
            keywords: ["avatar", "circle", "profile", "round", "png", "dp", "원형", "프로필", "프사", "아바타", "동그랗게"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-product-square",
            prompt: String(localized: "Remove background and fit on a clean white 1:1 square"),
            siriHint: String(localized: "\"Prepare product photo in Studio\""),
            keywords: ["product", "ecommerce", "shop", "store", "white", "1:1", "square", "상품", "쇼핑몰", "스마트스토어", "쿠팡", "누끼", "흰배경"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-flip-h",
            prompt: String(localized: "Flip image horizontally (mirror)"),
            siriHint: String(localized: "\"Flip image horizontally in Studio\""),
            keywords: ["flip", "mirror", "horizontal", "selfie", "좌우반전", "거울", "뒤집기", "셀카"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-warm-tone",
            prompt: String(localized: "Apply a warm golden-hour color grade"),
            siriHint: String(localized: "\"Apply warm tone filter in Studio\""),
            keywords: ["warm", "golden", "sunset", "cozy", "filter", "tone", "따뜻한", "노을", "감성", "색감", "필터"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-vivid-pop",
            prompt: String(localized: "Boost color vibrance and contrast for social sharing"),
            siriHint: String(localized: "\"Apply vivid color filter in Studio\""),
            keywords: ["vivid", "vibrant", "pop", "color", "food", "bright", "선명한", "생생한", "음식", "색감보정", "화사하게"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-sepia",
            prompt: String(localized: "Apply a classic warm sepia vintage tone"),
            siriHint: String(localized: "\"Apply sepia filter in Studio\""),
            keywords: ["sepia", "classic", "antique", "old", "vintage", "세피아", "옛날", "빈티지", "레트로"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-sharpen",
            prompt: String(localized: "Sharpen fine details and crisp edges"),
            siriHint: String(localized: "\"Sharpen image in Studio\""),
            keywords: ["sharpen", "crisp", "clear", "focus", "blurry", "선명하게", "또렷하게", "흐린사진", "보정"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-receipt-csv",
            prompt: String(localized: "Scan receipt and extract items into an expense CSV"),
            siriHint: String(localized: "\"Scan receipt to expense CSV with Studio\""),
            keywords: ["receipt", "expense", "csv", "accounting", "tax", "영수증", "지출", "경비", "가계부", "엑셀", "정산"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-qr-decode",
            prompt: String(localized: "Scan and decode any QR code or barcode in this image"),
            siriHint: String(localized: "\"Scan QR code in Studio\""),
            keywords: ["qr", "barcode", "scan", "decode", "link", "url", "큐알", "바코드", "스캔", "읽기", "링크추출"],
            requirement: .image,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-translate-ocr",
            prompt: String(localized: "Extract text from this image and translate it naturally"),
            siriHint: String(localized: "\"Translate text in image with Studio\""),
            keywords: ["ocr", "translate", "menu", "sign", "foreign", "이미지번역", "사진번역", "메뉴판", "간판", "번역"],
            requirement: .image,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-img-whiteboard-pdf",
            prompt: String(localized: "Perspective-scan whiteboard or notes and save as clean PDF"),
            siriHint: String(localized: "\"Scan whiteboard to PDF in Studio\""),
            keywords: ["whiteboard", "notes", "scan", "pdf", "class", "meeting", "칠판", "화이트보드", "필기", "스캔", "피디에프"],
            requirement: .image,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-45-insta",
            prompt: String(localized: "Smart-crop to 4:5 portrait and add a clean white border"),
            siriHint: String(localized: "\"Prepare Instagram photo in Studio\""),
            keywords: ["4:5", "instagram", "border", "frame", "portrait", "인스타", "피드", "여백", "테두리", "크롭"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-916-story",
            prompt: String(localized: "Fit photo into 9:16 story canvas with blurred backdrop"),
            siriHint: String(localized: "\"Fit image to 9:16 story in Studio\""),
            keywords: ["9:16", "story", "reels", "wallpaper", "blur", "스토리", "배경화면", "세로", "블러"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-png-lossless",
            prompt: String(localized: "Convert image to crisp lossless PNG"),
            siriHint: String(localized: "\"Convert image to PNG with MyConverter\""),
            keywords: ["png", "lossless", "convert", "highquality", "변환", "무손실", "고화질"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-heic-compact",
            prompt: String(localized: "Convert image to space-saving Apple HEIC"),
            siriHint: String(localized: "\"Convert image to HEIC with MyConverter\""),
            keywords: ["heic", "heif", "apple", "iphone", "compact", "save space", "아이폰", "용량절약", "변환"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-upscale-webp",
            prompt: String(localized: "Upscale 2×, denoise, and optimize as lightweight WebP"),
            siriHint: String(localized: "\"Upscale and optimize image in Studio\""),
            keywords: ["upscale", "denoise", "webp", "2x", "web", "업스케일", "고화질", "웹최적화", "용량"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-stitch-horizontal",
            prompt: String(localized: "Stitch these images side-by-side horizontally"),
            siriHint: String(localized: "\"Stitch images horizontally in Studio\""),
            keywords: ["stitch", "horizontal", "side", "panorama", "가로", "이어붙이기", "나란히", "합치기"],
            requirement: .multipleImages,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-batch-privacy",
            prompt: String(localized: "Make all photos privacy-safe: mosaic faces and scrub GPS"),
            siriHint: String(localized: "\"Make photos privacy-safe with Studio\""),
            keywords: ["batch", "all", "privacy", "mosaic", "gps", "exif", "일괄", "개인정보", "얼굴모자이크", "위치제거"],
            requirement: .multipleImages,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-img-batch-webp",
            prompt: String(localized: "Batch convert and optimize all images to WebP"),
            siriHint: String(localized: "\"Convert images to WebP with MyConverter\""),
            keywords: ["batch", "all", "webp", "optimize", "web", "일괄변환", "웹최적화", "압축"],
            requirement: .multipleImages,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-img-dedup-clean",
            prompt: String(localized: "Find near-duplicate photos and keep the sharpest shots"),
            siriHint: String(localized: "\"Find duplicate photos in Studio\""),
            keywords: ["duplicate", "similar", "dedup", "burst", "clean", "중복사진", "유사사진", "연사정리", "베스트컷"],
            requirement: .multipleImages,
            category: .intelligence
        ),
        // Expanded Corpus — Rich Audio Workflows
        StudioSearchableSuggestion(
            id: "cat-aud-podcast-master",
            prompt: String(localized: "Trim silence, normalize loudness, and export clean MP3"),
            siriHint: String(localized: "\"Master podcast audio in Studio\""),
            keywords: ["podcast", "master", "normalize", "silence", "mp3", "voice", "팟캐스트", "음량정규화", "무음제거", "방송"],
            requirement: .audio,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-lecture-study",
            prompt: String(localized: "Transcribe recording and build a study guide with quiz"),
            siriHint: String(localized: "\"Create study guide from audio in Studio\""),
            keywords: ["lecture", "study", "quiz", "transcribe", "notes", "강의", "녹음", "시험", "퀴즈", "요약"],
            requirement: .audio,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-translate-voice",
            prompt: String(localized: "Transcribe speech and translate the transcript naturally"),
            siriHint: String(localized: "\"Transcribe and translate audio in Studio\""),
            keywords: ["translate", "transcribe", "english", "korean", "interview", "음성번역", "녹음번역", "인터뷰", "통역"],
            requirement: .audio,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-wav-lossless",
            prompt: String(localized: "Convert audio to uncompressed studio WAV"),
            siriHint: String(localized: "\"Convert audio to WAV with MyConverter\""),
            keywords: ["wav", "uncompressed", "lossless", "studio", "daw", "무손실", "웨이브", "편집용"],
            requirement: .audio,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-opus-compact",
            prompt: String(localized: "Compress audio to ultra-compact Opus for sharing"),
            siriHint: String(localized: "\"Convert audio to Opus with MyConverter\""),
            keywords: ["opus", "ogg", "compact", "small", "compress", "초경량", "압축", "용량줄이기"],
            requirement: .audio,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-slow-language",
            prompt: String(localized: "Slow down audio to 0.8× for language listening practice"),
            siriHint: String(localized: "\"Slow down audio in Studio\""),
            keywords: ["slow", "0.8x", "language", "listening", "study", "느리게", "어학", "리스닝", "쉐도잉"],
            requirement: .audio,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-srt-captions",
            prompt: String(localized: "Generate timestamped SRT subtitles from this audio"),
            siriHint: String(localized: "\"Generate SRT from audio in Studio\""),
            keywords: ["srt", "subtitle", "timestamp", "caption", "자막", "타임스탬프", "전사"],
            requirement: .audio,
            category: .intelligence
        ),
        // Expanded Corpus — Rich PDF Workflows
        StudioSearchableSuggestion(
            id: "cat-pdf-ocr-summarize",
            prompt: String(localized: "OCR this scanned PDF and summarize key takeaways"),
            siriHint: String(localized: "\"OCR and summarize PDF in Studio\""),
            keywords: ["ocr", "scan", "summarize", "extract", "스캔", "요약", "텍스트추출", "핵심정리"],
            requirement: .pdf,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-translate-ko",
            prompt: String(localized: "Translate this PDF naturally into Korean"),
            siriHint: String(localized: "\"Translate PDF into Korean in Studio\""),
            keywords: ["translate", "korean", "paper", "manual", "번역", "한국어", "한글번역", "논문번역"],
            requirement: .pdf,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-translate-en",
            prompt: String(localized: "Translate this PDF naturally into English"),
            siriHint: String(localized: "\"Translate PDF into English in Studio\""),
            keywords: ["translate", "english", "global", "번역", "영어", "영문번역"],
            requirement: .pdf,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-table-csv",
            prompt: String(localized: "Extract tables from this PDF into a clean CSV spreadsheet"),
            siriHint: String(localized: "\"Extract PDF table to CSV in Studio\""),
            keywords: ["table", "csv", "excel", "data", "extract", "표추출", "엑셀", "스프레드시트", "데이터"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-4up-handout",
            prompt: String(localized: "Arrange into a 4-up compact print handout PDF"),
            siriHint: String(localized: "\"Create 4-up handout PDF in Studio\""),
            keywords: ["4up", "handout", "print", "save paper", "4쪽", "모아찍기", "유인물", "인쇄"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-rotate-90",
            prompt: String(localized: "Rotate all PDF pages 90° clockwise"),
            siriHint: String(localized: "\"Rotate PDF pages in Studio\""),
            keywords: ["rotate", "90", "orientation", "landscape", "회전", "돌리기", "가로", "방향"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-unlock",
            prompt: String(localized: "Unlock this password-protected PDF"),
            siriHint: String(localized: "\"Unlock PDF in Studio\""),
            keywords: ["unlock", "decrypt", "password", "remove", "암호해제", "잠금해제", "비밀번호"],
            requirement: .pdf,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-jpg-pages",
            prompt: String(localized: "Export every PDF page as lightweight JPEG images"),
            siriHint: String(localized: "\"Convert PDF pages to JPEG in Studio\""),
            keywords: ["jpg", "jpeg", "pages", "export", "image", "이미지변환", "사진변환", "페이지"],
            requirement: .pdf,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-contract-review",
            prompt: String(localized: "Extract key clauses, dates, obligations, and parties from this PDF"),
            siriHint: String(localized: "\"Analyze contract PDF in Studio\""),
            keywords: ["contract", "clauses", "dates", "legal", "review", "agreement", "계약서", "조항", "날짜", "검토", "핵심"],
            requirement: .pdf,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-mindmap",
            prompt: String(localized: "Visualize this PDF's key concepts as a radial mind map PNG"),
            siriHint: String(localized: "\"Create mind map from PDF in Studio\""),
            keywords: ["mindmap", "visual", "diagram", "study", "마인드맵", "시각화", "도식화", "정리"],
            requirement: .pdf,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-roadmap",
            prompt: String(localized: "Turn this PDF plan into a visual timeline roadmap PNG"),
            siriHint: String(localized: "\"Create roadmap infographic in Studio\""),
            keywords: ["roadmap", "timeline", "milestone", "schedule", "로드맵", "타임라인", "일정표", "인포그래픽"],
            requirement: .pdf,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-carousel",
            prompt: String(localized: "Summarize this PDF into a 5-slide 4:5 social carousel"),
            siriHint: String(localized: "\"Create social carousel from PDF in Studio\""),
            keywords: ["carousel", "instagram", "cardnews", "linkedin", "카드뉴스", "인스타", "캐러셀", "요약"],
            requirement: .pdf,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-checklist",
            prompt: String(localized: "Extract actionable tasks from this PDF into a printable checklist PDF"),
            siriHint: String(localized: "\"Create checklist from PDF in Studio\""),
            keywords: ["checklist", "todo", "action", "tasks", "체크리스트", "할일", "액션아이템"],
            requirement: .pdf,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-pdf-voiceover",
            prompt: String(localized: "Summarize this PDF and synthesize spoken voiceover audio (.m4a)"),
            siriHint: String(localized: "\"Create audio summary of PDF in Studio\""),
            keywords: ["voiceover", "audiobook", "tts", "listen", "read", "오디오북", "읽어주기", "음성요약", "듣기"],
            requirement: .pdf,
            category: .conversion
        ),
        // Expanded Corpus — Text / Data / Subtitle / Mixed Workflows
        StudioSearchableSuggestion(
            id: "cat-txt-csv-to-json",
            prompt: String(localized: "Convert CSV table cleanly into formatted JSON"),
            siriHint: String(localized: "\"Convert CSV to JSON in Studio\""),
            keywords: ["csv", "json", "convert", "format", "api", "dev", "변환", "데이터", "개발"],
            requirement: .text,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-json-to-csv",
            prompt: String(localized: "Convert JSON records cleanly into an Excel-ready CSV"),
            siriHint: String(localized: "\"Convert JSON to CSV in Studio\""),
            keywords: ["json", "csv", "excel", "table", "convert", "엑셀", "표", "변환"],
            requirement: .text,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-data-profile",
            prompt: String(localized: "Profile dataset statistics, anomalies, and key insights"),
            siriHint: String(localized: "\"Profile dataset in Studio\""),
            keywords: ["profile", "stats", "statistics", "analyze", "insights", "csv", "통계", "데이터분석", "인사이트", "프로파일"],
            requirement: .text,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-sub-strip",
            prompt: String(localized: "Strip SRT/VTT timestamps into a clean readable transcript"),
            siriHint: String(localized: "\"Clean subtitle transcript in Studio\""),
            keywords: ["strip", "timestamp", "srt", "vtt", "transcript", "script", "타임스탬프제거", "대본", "스크립트", "자막정리"],
            requirement: .text,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-sub-shift-back",
            prompt: String(localized: "Shift subtitle timing earlier by -1.0 second"),
            siriHint: String(localized: "\"Shift subtitle timing earlier in Studio\""),
            keywords: ["shift", "earlier", "sync", "offset", "-1", "srt", "앞당기기", "싱크조정", "자막싱크"],
            requirement: .text,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-md-html",
            prompt: String(localized: "Render this Markdown document as a clean standalone HTML page"),
            siriHint: String(localized: "\"Convert Markdown to HTML in Studio\""),
            keywords: ["markdown", "html", "webpage", "blog", "convert", "마크다운", "웹페이지", "변환"],
            requirement: .text,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-meeting-actions",
            prompt: String(localized: "Organize notes into structured meeting minutes and action items"),
            siriHint: String(localized: "\"Create meeting minutes in Studio\""),
            keywords: ["meeting", "minutes", "action", "items", "todo", "회의록", "액션아이템", "정리", "할일"],
            requirement: .text,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-calendar-ics",
            prompt: String(localized: "Extract dates and schedules into an Apple Calendar (.ics) invite"),
            siriHint: String(localized: "\"Extract calendar event in Studio\""),
            keywords: ["calendar", "ics", "schedule", "date", "event", "캘린더", "일정", "등록", "초대장"],
            requirement: .text,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-translate-en",
            prompt: String(localized: "Translate this document naturally into English"),
            siriHint: String(localized: "\"Translate document into English in Studio\""),
            keywords: ["translate", "english", "번역", "영어", "영문"],
            requirement: .text,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-translate-ja",
            prompt: String(localized: "Translate this document naturally into Japanese"),
            siriHint: String(localized: "\"Translate document into Japanese in Studio\""),
            keywords: ["translate", "japanese", "번역", "일본어", "일어"],
            requirement: .text,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-flashcards",
            prompt: String(localized: "Turn these notes into printable Q&A study flashcards PDF"),
            siriHint: String(localized: "\"Create flashcards PDF in Studio\""),
            keywords: ["flashcards", "study", "quiz", "exam", "qa", "플래시카드", "암기", "시험", "퀴즈"],
            requirement: .text,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-txt-slides",
            prompt: String(localized: "Turn this document into a 5-slide 16:9 presentation deck"),
            siriHint: String(localized: "\"Create slide deck in Studio\""),
            keywords: ["slides", "deck", "presentation", "ppt", "keynote", "슬라이드", "발표자료", "피피티"],
            requirement: .text,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-ia-music-slideshow",
            prompt: String(localized: "Turn these photos and soundtrack into a 1080p slideshow video"),
            siriHint: String(localized: "\"Create photo slideshow with music in Studio\""),
            keywords: ["slideshow", "music", "photos", "video", "soundtrack", "슬라이드쇼", "배경음악", "포토무비", "영상제작"],
            requirement: .imageAndAudio,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-zip-list-inspect",
            prompt: String(localized: "List all files, folder structure, and sizes inside this ZIP"),
            siriHint: String(localized: "\"Inspect ZIP contents in Studio\""),
            keywords: ["zip", "list", "contents", "inspect", "tree", "목록", "내용확인", "압축파일"],
            requirement: .zip,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-any-sha256",
            prompt: String(localized: "Compute SHA-256 integrity checksums for all attached files"),
            siriHint: String(localized: "\"Verify file checksum in Studio\""),
            keywords: ["sha256", "hash", "checksum", "verify", "integrity", "해시", "체크섬", "무결성", "검증"],
            requirement: .anyFile,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-any-timeline-png",
            prompt: String(localized: "Design a visual project roadmap or timeline infographic PNG"),
            siriHint: String(localized: "\"Create timeline infographic in Studio\""),
            keywords: ["timeline", "roadmap", "project", "infographic", "milestone", "타임라인", "로드맵", "일정", "인포그래픽"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-any-social-carousel",
            prompt: String(localized: "Create a 5-slide 4:5 Instagram carousel on any topic"),
            siriHint: String(localized: "\"Create Instagram carousel in Studio\""),
            keywords: ["carousel", "instagram", "cardnews", "5", "slides", "카드뉴스", "인스타", "캐러셀"],
            requirement: .fileFreeOrAny,
            category: .creative
        ),
        // Quantum Apple-Framework Studio Workflows
        StudioSearchableSuggestion(
            id: "cat-aud-audio-midi",
            prompt: String(localized: "Transcribe melody & chords into an editable MIDI score (.mid)"),
            siriHint: String(localized: "\"Transcribe audio to MIDI in Studio\""),
            keywords: ["midi", "mid", "melody", "chords", "score", "piano", "garageband", "logic", "미디", "악보", "멜로디", "코드", "피아노롤", "楽譜", "扒谱", "樂譜", "partitura", "partition", "noten"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-midi-audio",
            prompt: String(localized: "Render this MIDI score into warm studio piano audio (.m4a)"),
            siriHint: String(localized: "\"Render MIDI score to audio in Studio\""),
            keywords: ["midi", "mid", "render", "synth", "piano", "audio", "m4a", "미디", "오디오", "피아노", "연주", "合成", "レンダリング"],
            requirement: .midiFile,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-stem-sep",
            prompt: String(localized: "Separate vocals and karaoke instrumental stems (.m4a)"),
            siriHint: String(localized: "\"Separate audio vocals and instrumental in Studio\""),
            keywords: ["stems", "vocals", "instrumental", "karaoke", "mr", "acapella", "separate", "remove", "보컬", "분리", "제거", "반주", "노래방", "아카펠라", "カラオケ", "ボーカル分離", "伴奏", "人声分离", "人聲分離", "stems"],
            requirement: .audioOrVideo,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-aud-spatial-8d",
            prompt: String(localized: "Transform into immersive 3D Spatial 8D binaural audio (.m4a)"),
            siriHint: String(localized: "\"Render 3D spatial 8D audio in Studio\""),
            keywords: ["8d", "spatial", "binaural", "3d", "hrtf", "concert", "hall", "surround", "공간음향", "입체음향", "공간", "立体音響", "空间音频", "空間音訊", "espacial", "raumklang"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-depth-parallax",
            prompt: String(localized: "Bring this photo to life as a 2.5D neural depth-parallax video (.mp4)"),
            siriHint: String(localized: "\"Create 2.5D depth-parallax video in Studio\""),
            keywords: ["parallax", "2.5d", "depth", "3d", "motion", "animate", "live", "dolly", "video", "mp4", "움직이는", "입체영상", "패럴랙스", "깊이", "시차", "立体動画", "视差视频", "視差影片"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-wipe-reveal",
            prompt: String(localized: "Create a Vision-aligned Before & After liquid wipe reveal video (.mp4)"),
            siriHint: String(localized: "\"Create before and after wipe video in Studio\""),
            keywords: ["wipe", "before", "after", "reveal", "comparison", "video", "mp4", "비포애프터", "와이프", "전후비교", "영상", "比較動画", "对比视频", "對比影片"],
            requirement: .multipleImages,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-font-specimen",
            prompt: String(localized: "Build an interactive CoreText Type Specimen & CSS/SwiftUI kit (.html)"),
            siriHint: String(localized: "\"Create font type specimen in Studio\""),
            keywords: ["font", "typeface", "specimen", "glyph", "ttf", "otf", "typography", "css", "swiftui", "폰트", "서체", "글꼴", "견본", "フォント", "字体", "字體", "schrift", "police", "fuente"],
            requirement: .fontFile,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-docs-research-matrix",
            prompt: String(localized: "Cross-check all documents into a cited Research Matrix & conflict brief (.html)"),
            siriHint: String(localized: "\"Synthesize multi-document research matrix in Studio\""),
            keywords: ["research", "matrix", "citation", "cross-check", "conflict", "consensus", "compare", "synthesis", "교차검증", "교차분석", "모순", "인용", "매트릭스", "리서치", "クロスチェック", "交叉验证", "交叉驗證"],
            requirement: .multipleFiles,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-audio-haptic-ahap",
            prompt: String(localized: "Generate a CoreHaptics tactile vibration pattern (.ahap) from this audio"),
            siriHint: String(localized: "\"Generate haptic pattern in Studio\""),
            keywords: ["haptic", "ahap", "tactile", "vibration", "corehaptics", "iphone", "beat", "rumble", "bass", "xcode", "햅틱", "진동", "진동패턴", "촉각", "触覚", "触感", "觸感", "haptisch", "haptique", "háptico"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-img-dynamic-wallpaper",
            prompt: String(localized: "Build a macOS Light/Dark Dynamic Appearance Wallpaper (.heic)"),
            siriHint: String(localized: "\"Create dynamic wallpaper in Studio\""),
            keywords: ["dynamic", "wallpaper", "heic", "light", "dark", "appearance", "macos", "desktop", "day", "night", "twilight", "다이나믹", "다이내믹", "배경화면", "월페이퍼", "라이트", "다크", "ダイナミック壁紙", "动态壁纸", "動態桌布"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-media-body-pose",
            prompt: String(localized: "Analyze full-body pose & joint angles with Vision AI HUD"),
            siriHint: String(localized: "\"Analyze body pose in Studio\""),
            keywords: ["pose", "body", "skeleton", "biomechanics", "joint", "angle", "posture", "workout", "fitness", "golf", "dance", "vision", "자세", "스켈레톤", "관절", "각도", "폼체크", "운동", "姿勢", "姿态", "姿態"],
            requirement: .imageOrVideo,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-audio-lyric-video",
            prompt: String(localized: "Render a vertical 9:16 Liquid Glass synced lyric video (.mp4)"),
            siriHint: String(localized: "\"Create synced lyric video in Studio\""),
            keywords: ["lyric", "lyrics", "video", "kinetic", "lrc", "karaoke", "synced", "apple music", "mp4", "reels", "shorts", "가사", "가사영상", "리릭", "비디오", "노래방", "歌詞動画", "歌词视频", "歌詞影片"],
            requirement: .audioVideoOrText,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-convert-lrc",
            prompt: String(localized: "Convert audio or subtitles into synced LRC lyrics (.lrc)"),
            siriHint: String(localized: "\"Export synced LRC lyrics in Studio\""),
            keywords: ["lrc", "lyric", "lyrics", "synced", "timestamp", "srt", "vtt", "가사", "싱크가사", "가사파일", "歌詞"],
            requirement: .audioVideoOrText,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-audio-master-lufs",
            prompt: String(localized: "Master this track to -14 LUFS with studio EQ & true-peak limiter (.m4a)"),
            siriHint: String(localized: "\"Master audio track in Studio\""),
            keywords: ["master", "mastering", "lufs", "eq", "limiter", "loudness", "broadcast", "punchy", "spotify", "apple music", "m4a", "마스터링", "음압", "이퀄라이저", "리미터", "방송", "マスタリング", "母带"],
            requirement: .audioOrVideo,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-audio-lofi-vinyl",
            prompt: String(localized: "Remix into warm Lo-Fi Vinyl aesthetic with subtle crackle (.m4a)"),
            siriHint: String(localized: "\"Transform audio to Lo-Fi Vinyl in Studio\""),
            keywords: ["lofi", "lo-fi", "vinyl", "chill", "tape", "warm", "crackle", "reverb", "slow", "m4a", "로파이", "바이닐", "LP", "칠", "잔잔"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-audio-slowed-reverb",
            prompt: String(localized: "Transform into dreamy Slowed + Reverb audio (.m4a)"),
            siriHint: String(localized: "\"Create Slowed and Reverb audio in Studio\""),
            keywords: ["slowed", "reverb", "dreamy", "vaporwave", "cathedral", "pitch", "m4a", "슬로우", "리버브", "몽환"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-audio-nightcore",
            prompt: String(localized: "Transform into energetic Nightcore remix (.m4a)"),
            siriHint: String(localized: "\"Create Nightcore remix in Studio\""),
            keywords: ["nightcore", "speed", "pitch", "fast", "anime", "remix", "m4a", "나이트코어", "빠르게"],
            requirement: .audioOrVideo,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-sqlite-explore-html",
            prompt: String(localized: "Inspect this SQLite database schema & rows as an interactive HTML explorer"),
            siriHint: String(localized: "\"Explore SQLite database in Studio\""),
            keywords: ["sqlite", "sqlite3", "db", "database", "sql", "schema", "table", "explorer", "dashboard", "html", "데이터베이스", "스키마", "테이블", "탐색", "データベース", "数据库", "資料庫"],
            requirement: .sqliteFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-sqlite-export-csv",
            prompt: String(localized: "Export the main SQLite table to a clean CSV spreadsheet"),
            siriHint: String(localized: "\"Export SQLite table to CSV in Studio\""),
            keywords: ["sqlite", "db", "database", "csv", "excel", "table", "export", "데이터베이스", "엑셀", "내보내기"],
            requirement: .sqliteFile,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-sqlite-export-json",
            prompt: String(localized: "Export all SQLite tables into structured JSON"),
            siriHint: String(localized: "\"Export SQLite database to JSON in Studio\""),
            keywords: ["sqlite", "db", "database", "json", "export", "dump", "데이터베이스", "내보내기"],
            requirement: .sqliteFile,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-img-swatch-ase",
            prompt: String(localized: "Extract an AI-named Adobe Swatch color palette (.ase)"),
            siriHint: String(localized: "\"Extract Adobe Swatch palette in Studio\""),
            keywords: ["ase", "swatch", "palette", "adobe", "photoshop", "illustrator", "procreate", "figma", "color", "hex", "스와치", "팔레트", "색상표", "スウォッチ", "色板"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-raw-develop-natural",
            prompt: String(localized: "Develop this Camera RAW photo in Natural Display P3 (.heic)"),
            siriHint: String(localized: "\"Develop Camera RAW photo in Studio\""),
            keywords: ["raw", "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "develop", "ciraw", "p3", "heic", "camera", "현상", "로우", "카메라", "現像", "冲洗", "entwickeln", "revelar", "développer"],
            requirement: .image,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-raw-hdr-recover",
            prompt: String(localized: "Develop Camera RAW with HDR highlight & shadow recovery (.heic)"),
            siriHint: String(localized: "\"Recover RAW highlights in Studio\""),
            keywords: ["raw", "dng", "hdr", "highlight", "shadow", "recover", "dynamic", "range", "exposure", "ev", "overexposed", "backlit", "하이라이트", "암부", "역광", "복원", "현상", "白飛び", "过曝"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-raw-filmic-warm",
            prompt: String(localized: "Develop Camera RAW with Filmic Warm color grade (.heic)"),
            siriHint: String(localized: "\"Develop warm filmic RAW in Studio\""),
            keywords: ["raw", "dng", "filmic", "warm", "portra", "gold", "film", "develop", "analog", "필름", "따뜻한", "현상", "フィルム", "胶片"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-raw-editorial-mono",
            prompt: String(localized: "Develop Camera RAW into crisp Editorial Monochrome (.png)"),
            siriHint: String(localized: "\"Develop monochrome RAW in Studio\""),
            keywords: ["raw", "dng", "mono", "monochrome", "bw", "noir", "black", "white", "editorial", "흑백", "모노", "현상", "モノクロ", "黑白"],
            requirement: .image,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-wallet-pass-create",
            prompt: String(localized: "Turn this ticket into an interactive Apple Wallet pass (.pkpass)"),
            siriHint: String(localized: "\"Create Apple Wallet pass in Studio\""),
            keywords: ["pkpass", "wallet", "pass", "passkit", "ticket", "boarding", "flight", "coupon", "voucher", "barcode", "qr", "월렛", "패스", "티켓", "탑승권", "보딩패스", "쿠폰", "ウォレット", "チケット", "搭乗券", "登机牌", "bordkarte", "billet"],
            requirement: .anyFile,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-wallet-pass-inspect",
            prompt: String(localized: "Inspect this Apple Wallet pass, fields & barcode (.pkpass)"),
            siriHint: String(localized: "\"Inspect Apple Wallet pass in Studio\""),
            keywords: ["pkpass", "wallet", "pass", "inspect", "barcode", "signature", "json", "월렛", "패스", "검사", "바코드", "ウォレット"],
            requirement: .walletPassFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-musicxml-transcribe",
            prompt: String(localized: "Transcribe melody into engraved MusicXML sheet music (.musicxml)"),
            siriHint: String(localized: "\"Transcribe audio to MusicXML in Studio\""),
            keywords: ["musicxml", "mxl", "sheet", "music", "score", "staff", "notation", "notes", "treble", "clef", "musescore", "midi", "악보", "오선지", "계이름", "채보", "楽譜", "五線譜", "乐谱", "noten", "partitura", "partition"],
            requirement: .audioOrMIDI,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-musicxml-transpose",
            prompt: String(localized: "Transpose this MusicXML sheet score up +2 semitones (.musicxml)"),
            siriHint: String(localized: "\"Transpose MusicXML score in Studio\""),
            keywords: ["musicxml", "mxl", "transpose", "key", "semitone", "pitch", "shift", "sheet", "score", "악보", "이조", "키", "반음", "移調", "移调"],
            requirement: .musicXMLFile,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-anki-deck-build",
            prompt: String(localized: "Build an Anki spaced-repetition flashcard deck (.apkg)"),
            siriHint: String(localized: "\"Create Anki flashcard deck in Studio\""),
            keywords: ["anki", "apkg", "flashcard", "flashcards", "deck", "study", "srs", "memorize", "exam", "vocab", "quiz", "안키", "암기", "암기카드", "플래시카드", "단어장", "시험", "暗記", "アンキ", "闪卡", "閃卡", "karteikarten"],
            requirement: .fileFreeOrAny,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-long-exposure-silky",
            prompt: String(localized: "Blend frames into a silky ND long-exposure photo (.png)"),
            siriHint: String(localized: "\"Create long-exposure photo in Studio\""),
            keywords: ["long", "exposure", "nd", "silky", "water", "waterfall", "clouds", "crowd", "stack", "stabilize", "average", "장노출", "물결", "폭포", "사람지우기", "長時間露光", "长曝光", "langzeitbelichtung", "pose"],
            requirement: .videoOrBurstImages,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-light-trails-neon",
            prompt: String(localized: "Blend frames into glowing neon light trails (.png)"),
            siriHint: String(localized: "\"Create light-trails photo in Studio\""),
            keywords: ["light", "trail", "trails", "neon", "star", "traffic", "fireworks", "streak", "night", "long", "exposure", "빛궤적", "궤적", "별궤적", "야경", "불꽃", "光跡", "光轨"],
            requirement: .videoOrBurstImages,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-chrono-sequence",
            prompt: String(localized: "Create a stroboscopic action chrono-sequence photo (.png)"),
            siriHint: String(localized: "\"Create action chrono-sequence in Studio\""),
            keywords: ["chrono", "stroboscopic", "action", "sequence", "ghost", "motion", "trail", "sports", "jump", "dance", "잔상", "연속동작", "크로노", "스포츠", "残像", "连拍残影"],
            requirement: .videoOrBurstImages,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-unified-diff-patch",
            prompt: String(localized: "Generate a POSIX unified diff patch (.diff) comparing these files"),
            siriHint: String(localized: "\"Generate unified diff patch in Studio\""),
            keywords: ["diff", "patch", "unified", "git", "compare", "delta", "hunk", "changes", "code", "version", "디프", "패치", "비교", "변경점", "差分", "差异"],
            requirement: .multipleText,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-plist-to-json",
            prompt: String(localized: "Convert this Apple .plist property list to formatted JSON"),
            siriHint: String(localized: "\"Convert plist to JSON in Studio\""),
            keywords: ["plist", "bplist", "property", "list", "info", "json", "xml", "binary", "decode", "apple", "xcode", "프로퍼티", "변환", "バイナリ"],
            requirement: .plistOrCatalogFile,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-xcstrings-audit",
            prompt: String(localized: "Audit .xcstrings localization coverage & missing translations"),
            siriHint: String(localized: "\"Audit String Catalog in Studio\""),
            keywords: ["xcstrings", "localization", "l10n", "i18n", "catalog", "missing", "untranslated", "coverage", "audit", "xcode", "csv", "로컬라이징", "번역누락", "다국어", "감사", "未翻訳", "未翻译"],
            requirement: .plistOrCatalogFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-xlsx-build",
            prompt: String(localized: "Convert this dataset into a styled Excel workbook (.xlsx)"),
            siriHint: String(localized: "\"Build Excel XLSX workbook in Studio\""),
            keywords: ["xlsx", "excel", "workbook", "spreadsheet", "sheet", "table", "numbers", "csv", "json", "sqlite", "엑셀", "스프레드시트", "エクセル", "工作簿", "表格", "tabellenkalkulation", "hoja", "feuille"],
            requirement: .excelOrTabular,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-xlsx-csv",
            prompt: String(localized: "Export the primary Excel sheet cleanly to CSV"),
            siriHint: String(localized: "\"Convert Excel XLSX to CSV in Studio\""),
            keywords: ["xlsx", "excel", "csv", "export", "sheet", "table", "엑셀", "내보내기", "변환"],
            requirement: .excelOrTabular,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-xlsx-json",
            prompt: String(localized: "Convert all Excel sheets into structured JSON"),
            siriHint: String(localized: "\"Convert Excel XLSX to JSON in Studio\""),
            keywords: ["xlsx", "excel", "json", "sheets", "structured", "api", "엑셀", "변환"],
            requirement: .excelOrTabular,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-docx-build",
            prompt: String(localized: "Convert this document into an editable styled Word file (.docx)"),
            siriHint: String(localized: "\"Convert to Word DOCX in Studio\""),
            keywords: ["docx", "word", "document", "pages", "editable", "report", "pdf", "markdown", "워드", "문서", "변환", "ワード", "文档"],
            requirement: .wordOrDocument,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-docx-pdf",
            prompt: String(localized: "Render this Word document (.docx) into an archival PDF"),
            siriHint: String(localized: "\"Convert Word DOCX to PDF in Studio\""),
            keywords: ["docx", "word", "pdf", "print", "archive", "render", "워드", "문서"],
            requirement: .wordOrDocument,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-docx-md",
            prompt: String(localized: "Convert this Word document (.docx) to clean Markdown"),
            siriHint: String(localized: "\"Convert Word DOCX to Markdown in Studio\""),
            keywords: ["docx", "word", "markdown", "md", "text", "extract", "워드", "마크다운"],
            requirement: .wordOrDocument,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-vault-lock",
            prompt: String(localized: "Encrypt attached file(s) inside a zero-knowledge AES-256 vault (.myvault)"),
            siriHint: String(localized: "\"Encrypt file in AES-256 vault\""),
            keywords: ["vault", "myvault", "aes", "aes-256", "gcm", "encrypt", "lock", "password", "passphrase", "secret", "confidential", "cryptokit", "암호화", "볼트", "잠금", "비밀", "暗号化", "加密", "verschlüsseln", "chiffrer", "cifrar"],
            requirement: .anyAttachedFile,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-vault-unlock",
            prompt: String(localized: "Decrypt & unlock this AES-256 encrypted Studio vault (.myvault)"),
            siriHint: String(localized: "\"Unlock encrypted Studio vault\""),
            keywords: ["vault", "myvault", "decrypt", "unlock", "open", "passphrase", "password", "aes", "복호화", "잠금해제", "볼트", "復号", "解密", "entschlüsseln", "déchiffrer"],
            requirement: .vaultFile,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-seal-embed",
            prompt: String(localized: "Embed an invisible SHA-256 copyright seal inside this PNG"),
            siriHint: String(localized: "\"Embed invisible watermark seal in Studio\""),
            keywords: ["seal", "invisible", "watermark", "steganography", "lsb", "copyright", "provenance", "sha256", "hidden", "png", "비가시", "워터마크", "저작권", "숨은", "不可視", "隐形水印"],
            requirement: .image,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-seal-verify",
            prompt: String(localized: "Verify & read embedded invisible provenance seal from this PNG"),
            siriHint: String(localized: "\"Verify invisible image watermark in Studio\""),
            keywords: ["seal", "verify", "check", "read", "invisible", "watermark", "steganography", "provenance", "sha256", "검증", "비가시", "워터마크", "저작권"],
            requirement: .image,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-cert-audit",
            prompt: String(localized: "Audit X.509 SSL/TLS certificate expiry, SANs & SHA-256 fingerprint"),
            siriHint: String(localized: "\"Audit X.509 certificate in Studio\""),
            keywords: ["x509", "ssl", "tls", "cert", "certificate", "pem", "cer", "crt", "der", "expiry", "san", "fingerprint", "https", "security", "인증서", "만료", "証明書", "证书", "證書", "zertifikat"],
            requirement: .certificateFile,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-cert-der",
            prompt: String(localized: "Convert this X.509 certificate between PEM and binary DER format"),
            siriHint: String(localized: "\"Convert certificate format in Studio\""),
            keywords: ["pem", "der", "cer", "crt", "cert", "certificate", "x509", "convert", "base64", "binary", "인증서", "변환"],
            requirement: .certificateFile,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-ipynb-py",
            prompt: String(localized: "Extract code cells from this Jupyter notebook into a clean .py script"),
            siriHint: String(localized: "\"Export Jupyter notebook to Python script\""),
            keywords: ["ipynb", "jupyter", "notebook", "python", "py", "script", "code", "cells", "extract", "주피터", "노트북", "파이썬"],
            requirement: .notebookOrTabular,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-ipynb-eda",
            prompt: String(localized: "Generate a Python 3 EDA Jupyter notebook (.ipynb) for this dataset"),
            siriHint: String(localized: "\"Create Jupyter EDA notebook in Studio\""),
            keywords: ["ipynb", "jupyter", "eda", "pandas", "matplotlib", "python", "notebook", "csv", "dataset", "analysis", "주피터", "데이터분석"],
            requirement: .notebookOrTabular,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-eml-reply",
            prompt: String(localized: "Inspect SPF/DKIM, summarize this email & draft a reply (.eml)"),
            siriHint: String(localized: "\"Summarize and reply to email in Studio\""),
            keywords: ["eml", "email", "mail", "mime", "spf", "dkim", "dmarc", "reply", "summarize", "이메일", "메일", "답장", "요약", "인증"],
            requirement: .emailFile,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-eml-extract",
            prompt: String(localized: "Extract all downloadable attachments from this email (.eml)"),
            siriHint: String(localized: "\"Extract email attachments in Studio\""),
            keywords: ["eml", "email", "mail", "attachments", "extract", "mime", "pdf", "이메일", "첨부파일", "추출"],
            requirement: .emailFile,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-spectrogram-audit",
            prompt: String(localized: "Verify true lossless quality with a forensic FFT spectrogram (.png)"),
            siriHint: String(localized: "\"Analyze audio spectrogram in Studio\""),
            keywords: ["spectrogram", "fft", "lossless", "flac", "cutoff", "brickwall", "forensic", "frequency", "magma", "aurora", "viridis", "crest", "clipping", "스펙트로그램", "무손실", "주파수", "スペクトログラム", "频谱图", "頻譜圖"],
            requirement: .audio,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-cbz-publish",
            prompt: String(localized: "Publish attached images or PDF pages as a swipeable .cbz comic archive"),
            siriHint: String(localized: "\"Publish CBZ comic archive in Studio\""),
            keywords: ["cbz", "comic", "manga", "rtl", "spread", "reader", "book", "zine", "archive", "pages", "만화", "코믹", "漫画"],
            requirement: .comicOrVisualPages,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-mermaid-diagram",
            prompt: String(localized: "Visualize this content as an offline interactive Mermaid diagram (.mmd)"),
            siriHint: String(localized: "\"Generate Mermaid diagram in Studio\""),
            keywords: ["mermaid", "mmd", "flowchart", "sequence", "state", "diagram", "architecture", "workflow", "graph", "머메이드", "플로우차트", "순서도", "다이어그램", "フローチャート", "流程图", "流程圖"],
            requirement: .mermaidOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-config-transcode",
            prompt: String(localized: "Transcode configuration cleanly between YAML, TOML & JSON"),
            siriHint: String(localized: "\"Convert structured config in Studio\""),
            keywords: ["yaml", "yml", "toml", "json", "config", "configuration", "convert", "transcode", "devops", "설정", "변환"],
            requirement: .configFile,
            category: .conversion
        ),
        StudioSearchableSuggestion(
            id: "cat-pptx-build",
            prompt: String(localized: "Build a styled 16:9 PowerPoint presentation (.pptx) with speaker notes"),
            siriHint: String(localized: "\"Build PowerPoint PPTX deck in Studio\""),
            keywords: ["pptx", "powerpoint", "keynote", "slides", "deck", "presentation", "speaker notes", "파워포인트", "프레젠테이션", "슬라이드", "발표자료", "パワポ", "演示文稿", "簡報"],
            requirement: .presentationOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-chordpro-sheet",
            prompt: String(localized: "Create a playable ChordPro guitar lead sheet (.cho) with chord diagrams"),
            siriHint: String(localized: "\"Generate ChordPro lead sheet in Studio\""),
            keywords: ["chordpro", "cho", "guitar", "chords", "fretboard", "strum", "capo", "transpose", "lead sheet", "songbook", "기타", "코드", "악보", "ギター", "和弦"],
            requirement: .chordProOrMedia,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-opml-mindmap",
            prompt: String(localized: "Synthesize an interactive OPML 2.0 mind map (.opml) for MindNode & XMind"),
            siriHint: String(localized: "\"Create OPML mind map in Studio\""),
            keywords: ["opml", "mindmap", "mind map", "outline", "mindnode", "xmind", "hierarchy", "마인드맵", "개요", "マインドマップ", "思维导图", "心智圖"],
            requirement: .mermaidOrAny,
            category: .creative
        ),
        StudioSearchableSuggestion(
            id: "cat-bib-extract",
            prompt: String(localized: "Extract academic BibTeX citations (.bib) with live APA/MLA/IEEE formatting"),
            siriHint: String(localized: "\"Extract BibTeX citations in Studio\""),
            keywords: ["bib", "bibtex", "ris", "citation", "bibliography", "apa", "mla", "ieee", "chicago", "doi", "arxiv", "paper", "참고문헌", "논문", "인용", "参考文献"],
            requirement: .bibliographyOrDoc,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-har-sanitize",
            prompt: String(localized: "Sanitize this HAR trace offline by redacting cookies, auth headers, and API tokens"),
            siriHint: String(localized: "\"Sanitize HAR network trace in Studio\""),
            keywords: ["har", "http", "network", "waterfall", "sanitize", "redact", "cookie", "token", "curl", "devtools", "네트워크", "트레이스", "보안"],
            requirement: .harTraceFile,
            category: .privacy
        ),
        StudioSearchableSuggestion(
            id: "cat-icc-extract",
            prompt: String(localized: "Extract ICC color profile (.icc) & inspect CIE 1931 gamut triangle"),
            siriHint: String(localized: "\"Inspect ICC color profile in Studio\""),
            keywords: ["icc", "icm", "colorsync", "gamut", "cie", "p3", "srgb", "adobe rgb", "rec2020", "prophoto", "색역", "프로파일", "色域"],
            requirement: .iccOrImage,
            category: .intelligence
        ),
        StudioSearchableSuggestion(
            id: "cat-latex-paper",
            prompt: String(localized: "Compile clean LaTeX math & scientific notes (.tex) with offline preview"),
            siriHint: String(localized: "\"Generate LaTeX document in Studio\""),
            keywords: ["latex", "tex", "math", "equation", "formula", "paper", "theorem", "amsmath", "레이텍", "수식", "논문", "数式", "公式"],
            requirement: .mermaidOrAny,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-rss-feed",
            prompt: String(localized: "Publish an Apple Podcasts–ready RSS 2.0 feed (.rss)"),
            siriHint: String(localized: "\"Build RSS podcast feed in Studio\""),
            keywords: ["rss", "atom", "feed", "podcast", "itunes", "enclosure", "newsletter", "json feed", "팟캐스트", "피드"],
            requirement: .rssOrMedia,
            category: .workflow
        ),
        StudioSearchableSuggestion(
            id: "cat-stl-sculpt",
            prompt: String(localized: "Sculpt a watertight 3D-printable relief / lithophane mesh (.stl)"),
            siriHint: String(localized: "\"Sculpt 3D STL relief in Studio\""),
            keywords: ["stl", "3d print", "lithophane", "relief", "heightmap", "mesh", "sculpt", "리소페인", "3d 프린팅", "부조", "浮雕"],
            requirement: .image,
            category: .creative
        )
    ]

    func runFollowUpPrompt(_ prompt: String) {
        promptText = prompt
        if canRun {
            runPrompt()
        }
    }

    /// Action-aware & format-aware natural-language follow-up prompts shown after a task completes
    /// so users can chain Apple Intelligence reasoning or next edits with a single tap.
    func contextualFollowUpPrompts(for result: StudioExecutionResult) -> [String] {
        let executedLower = (result.sourcePrompt ?? lastExecutedPrompt ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let learnedNext = StudioWorkspaceModel.savedPromptTransitions()[result.actionLabel.lowercased()] ?? []
        let base = !aiFollowUpPrompts.isEmpty ? aiFollowUpPrompts : fallbackFollowUpPrompts(for: result)
        var merged: [String] = []
        var seen = Set<String>()
        if !executedLower.isEmpty { seen.insert(executedLower) }
        // Surface up to 1 learned user transition first, then fill with AI / format-aware follow-ups
        for item in learnedNext.prefix(1) + base {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            merged.append(trimmed)
            if merged.count >= 3 { break }
        }
        return merged
    }

    private func fallbackFollowUpPrompts(for result: StudioExecutionResult) -> [String] {
        let actionLower = result.actionLabel.lowercased()
        if let text = result.textOutput, !text.isEmpty, result.outputFiles.isEmpty {
            if actionLower.contains("exif") {
                return [
                    String(localized: "Scrub GPS location & EXIF metadata for privacy"),
                    String(localized: "Make photo privacy-safe: mosaic faces, redact text, and scrub GPS")
                ]
            }
            return [
                String(localized: "Summarize this into 3 key bullet points"),
                String(localized: "Turn this into a 5-slide 16:9 presentation deck"),
                String(localized: "Save this as a clean PDF report")
            ]
        }
        if result.outputFiles.count >= 2 {
            let exts = result.outputFiles.map { $0.fileExtension.lowercased() }
            let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "tiff", "bmp", "avif"]
            let videoExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm"]
            let audioExts: Set<String> = ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus"]
            var suggestions = [
                String(localized: "Bundle all generated files into a single ZIP archive")
            ]
            if exts.allSatisfy({ imageExts.contains($0) }) {
                suggestions.append(String(localized: "Combine the output images into a single PDF"))
                suggestions.append(String(localized: "Auto-rename files using capture date and Vision AI content"))
            } else if exts.allSatisfy({ $0 == "pdf" }) {
                suggestions.append(String(localized: "Merge all output PDFs into a single PDF"))
            } else if exts.allSatisfy({ videoExts.contains($0) }) {
                suggestions.append(String(localized: "Merge all output videos into a single MP4"))
            } else if exts.allSatisfy({ audioExts.contains($0) }) {
                suggestions.append(String(localized: "Merge all output audio clips into a single M4A"))
            }
            return suggestions
        }
        if let first = result.outputFiles.first {
            let ext = first.fileExtension.lowercased()
            if ext == "pdf" {
                return [
                    String(localized: "Turn this into an interactive flashcard & quiz study guide"),
                    String(localized: "Compress this PDF to a smaller file size"),
                    String(localized: "Convert this PDF into eye-friendly Dark Mode")
                ]
            }
            if ext == "ics" {
                return [
                    String(localized: "Draft a ready-to-send email summary of this file")
                ]
            }
            if ext == "html" {
                return [
                    String(localized: "Save this as a clean PDF report"),
                    String(localized: "Draft a ready-to-send email summary of this file")
                ]
            }
            if ["mp4", "mov", "m4v", "mkv", "webm"].contains(ext) {
                return [
                    String(localized: "Pick top 3 sharpest hero thumbnails with Vision AI"),
                    String(localized: "Generate subtitles and burn them onto the video"),
                    String(localized: "Compress this video under 10 MB for sharing")
                ]
            }
            if ["mp3", "m4a", "wav", "flac", "aac", "m4r"].contains(ext) {
                return [
                    String(localized: "Render a waveform poster MP4 video"),
                    String(localized: "Trim silence and normalize audio loudness"),
                    String(localized: "Transcribe speech and turn into structured meeting notes")
                ]
            }
            if ext == "gif" {
                return [
                    String(localized: "Extract key frames from this animated image as PNGs"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ["csv", "tsv", "json"].contains(ext) {
                return [
                    String(localized: "Analyze this data and visualize top values as a bar chart PNG"),
                    String(localized: "Convert cleanly between CSV and formatted JSON"),
                    String(localized: "Redact emails, phone numbers, and personal info safely")
                ]
            }
            if ["srt", "vtt"].contains(ext) {
                return [
                    String(localized: "Render a vertical 9:16 Liquid Glass synced lyric video (.mp4)"),
                    String(localized: "Convert audio or subtitles into synced LRC lyrics (.lrc)"),
                    String(localized: "Strip timestamps into a clean text transcript")
                ]
            }
            if ext == "zip" {
                return [
                    String(localized: "List all files and sizes inside this ZIP archive"),
                    String(localized: "Compute SHA-256 checksum for this archive")
                ]
            }
            if ["usdz", "usd", "obj", "scn"].contains(ext) {
                return [
                    String(localized: "Bundle all generated files into a single ZIP archive"),
                    String(localized: "Compute SHA-256 checksum for this file")
                ]
            }
            if ext == "svg" {
                return [
                    String(localized: "Bundle all generated files into a single ZIP archive"),
                    String(localized: "Compute SHA-256 checksum for this file")
                ]
            }
            if ext == "epub" {
                return [
                    String(localized: "Draft a ready-to-send email summary for sharing this file"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ext == "cube" {
                return [
                    String(localized: "Compute SHA-256 checksum for this file"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ext == "mid" || ext == "midi" {
                return [
                    String(localized: "Engrave this MIDI score into MusicXML sheet music (.musicxml)"),
                    String(localized: "Render this MIDI score into warm studio piano audio (.m4a)"),
                    String(localized: "Render this MIDI score with warm electric Rhodes piano (.m4a)")
                ]
            }
            if ext == "ttf" || ext == "otf" || ext == "ttc" {
                return [
                    String(localized: "Build an interactive CoreText Type Specimen & CSS/SwiftUI kit (.html)"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ext == "ahap" {
                return [
                    String(localized: "Compute SHA-256 checksum for this file"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ["sqlite", "sqlite3", "db"].contains(ext) {
                return [
                    String(localized: "Inspect this SQLite database schema & rows as an interactive HTML explorer"),
                    String(localized: "Export the main SQLite table to a clean CSV spreadsheet"),
                    String(localized: "Export all SQLite tables into structured JSON")
                ]
            }
            if ext == "lrc" {
                return [
                    String(localized: "Render a vertical 9:16 Liquid Glass synced lyric video (.mp4)"),
                    String(localized: "Translate these lyrics on-device with Apple Translation")
                ]
            }
            if ext == "ase" || ext == "gpl" {
                return [
                    String(localized: "Bundle all generated files into a single ZIP archive"),
                    String(localized: "Compute SHA-256 checksum for this file")
                ]
            }
            if ext == "pkpass" {
                return [
                    String(localized: "Compute SHA-256 checksum for this file"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ext == "musicxml" || ext == "mxl" {
                return [
                    String(localized: "Transpose this MusicXML sheet score up +2 semitones (.musicxml)"),
                    String(localized: "Transpose this MusicXML sheet score down -2 semitones (.musicxml)"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ext == "apkg" {
                return [
                    String(localized: "Bundle all generated files into a single ZIP archive"),
                    String(localized: "Compute SHA-256 checksum for this file")
                ]
            }
            if ext == "diff" || ext == "patch" {
                return [
                    String(localized: "Summarize the key changes and impact of this patch"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ext == "plist" {
                return [
                    String(localized: "Convert this Apple .plist property list to formatted JSON"),
                    String(localized: "Encode this XML .plist into compact Apple Binary format")
                ]
            }
            if ext == "xcstrings" {
                return [
                    String(localized: "Export .xcstrings localization coverage audit to CSV"),
                    String(localized: "Compute SHA-256 checksum for this file")
                ]
            }
            if ext == "xlsx" {
                return [
                    String(localized: "Export the primary Excel sheet cleanly to CSV"),
                    String(localized: "Convert all Excel sheets into structured JSON"),
                    String(localized: "Encrypt attached file(s) inside a zero-knowledge AES-256 vault (.myvault)")
                ]
            }
            if ext == "docx" {
                return [
                    String(localized: "Render this Word document (.docx) into an archival PDF"),
                    String(localized: "Convert this Word document (.docx) to clean Markdown"),
                    String(localized: "Encrypt attached file(s) inside a zero-knowledge AES-256 vault (.myvault)")
                ]
            }
            if ext == "myvault" {
                return [
                    String(localized: "Compute SHA-256 checksum for this file"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ["pem", "cer", "crt", "der"].contains(ext) {
                return [
                    ext == "pem"
                        ? String(localized: "Convert this X.509 certificate to binary DER format (.der)")
                        : String(localized: "Convert this X.509 certificate to Base64 PEM format (.pem)"),
                    String(localized: "Compute SHA-256 checksum for this file")
                ]
            }
            if ext == "ipynb" {
                return [
                    String(localized: "Extract code cells from this Jupyter notebook into a clean .py script"),
                    String(localized: "Publish this Jupyter notebook (.ipynb) as a clean PDF report"),
                    String(localized: "Export this Jupyter notebook (.ipynb) to Markdown (.md)")
                ]
            }
            if ext == "eml" {
                return [
                    String(localized: "Summarize this email & draft a ready-to-send reply with AI"),
                    String(localized: "Extract all downloadable attachments from this email (.eml)"),
                    String(localized: "Archive this email (.eml) as a printable A4 PDF")
                ]
            }
            if ext == "cbz" {
                return [
                    String(localized: "Compute SHA-256 checksum for this file"),
                    String(localized: "Encrypt attached file(s) inside a zero-knowledge AES-256 vault (.myvault)")
                ]
            }
            if ext == "mmd" || ext == "mermaid" {
                return [
                    String(localized: "Explain this architecture flow step by step"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ext == "yaml" || ext == "yml" || ext == "toml" {
                return [
                    String(localized: "Convert this configuration cleanly to formatted JSON"),
                    ext == "toml"
                        ? String(localized: "Convert this configuration cleanly to YAML (.yaml)")
                        : String(localized: "Convert this configuration cleanly to TOML (.toml)")
                ]
            }
            if ext == "pptx" {
                return [
                    String(localized: "Export this PowerPoint presentation (.pptx) to widescreen PDF"),
                    String(localized: "Extract all slides & speaker notes to Markdown (.md)")
                ]
            }
            if ["cho", "chordpro", "chopro", "crd"].contains(ext) {
                return [
                    String(localized: "Render this ChordPro lead sheet into a printable PDF songbook with fretboard diagrams"),
                    String(localized: "Transpose this ChordPro sheet up +2 semitones (.cho)"),
                    String(localized: "Strip chord brackets and export clean lyrics (.txt)")
                ]
            }
            if ext == "opml" {
                return [
                    String(localized: "Convert this OPML mind map into a 16:9 PowerPoint presentation (.pptx)"),
                    String(localized: "Convert this OPML mind map into hierarchical Markdown (.md)"),
                    String(localized: "Export this OPML mind map as a Mermaid diagram (.mmd)")
                ]
            }
            if ["bib", "bibtex", "ris"].contains(ext) {
                return [
                    ext == "ris"
                        ? String(localized: "Convert this RIS reference library to BibTeX (.bib)")
                        : String(localized: "Convert this BibTeX library to APA Markdown references"),
                    String(localized: "Export these bibliographic references to a CSV literature table")
                ]
            }
            if ext == "har" {
                return [
                    String(localized: "Sanitize this HAR trace offline by redacting cookies, auth headers, and API tokens"),
                    String(localized: "Export safe cURL replay commands (.sh) from this HAR trace"),
                    String(localized: "Generate a forensic Markdown latency audit for this HAR trace")
                ]
            }
            if ext == "icc" || ext == "icm" {
                return [
                    String(localized: "Compute SHA-256 checksum for this file")
                ]
            }
            if ext == "tex" {
                return [
                    String(localized: "Typeset this LaTeX document (.tex) into a clean offline PDF"),
                    String(localized: "Convert this LaTeX document (.tex) to Markdown with math blocks")
                ]
            }
            if ext == "rss" || ext == "atom" {
                return [
                    String(localized: "Convert this RSS / Atom feed into a clean Markdown reader digest"),
                    String(localized: "Convert this RSS / Atom feed to JSON Feed 1.1 (.json)")
                ]
            }
            if ext == "stl" {
                return [
                    String(localized: "Compute SHA-256 checksum for this file"),
                    String(localized: "Bundle all generated files into a single ZIP archive")
                ]
            }
            if ["gpx", "geojson"].contains(ext) {
                return [
                    String(localized: "Draft a ready-to-send email summary of this file"),
                    String(localized: "Save this as a clean PDF report")
                ]
            }
            if ["swift", "py", "ts", "js", "go", "rs", "java", "kt", "sql", "css"].contains(ext) {
                return [
                    String(localized: "Map this code into an interactive architecture blueprint (.html)"),
                    String(localized: "Summarize the key architecture and logic")
                ]
            }
            if ["png", "jpg", "jpeg", "webp", "heic"].contains(ext) {
                if actionLower.contains("background") || ext == "png" {
                    return [
                        String(localized: "Fit on a clean white 1:1 square"),
                        String(localized: "Add a white die-cut sticker border to this PNG"),
                        String(localized: "Convert this image to WebP")
                    ]
                }
                return [
                    String(localized: "Auto-level horizon and pro-enhance color & clarity"),
                    String(localized: "Remove background as transparent PNG"),
                    String(localized: "Convert this image to WebP")
                ]
            }
        }
        return []
    }

    func runPrompt() {
        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }
        guard !attachedURLs.isEmpty || SmartPresetAssistant.availability == .available else { return }

        let urls = attachedURLs
        let hasVid = hasVideos
        let hasImg = hasImages
        let hasAud = hasAudio
        let hasPDF = hasPDFs
        let hasTextDoc = hasTextDocuments

        hasExecutedInSession = true
        showsSuggestions = false
        errorMessage = nil
        latestResult = nil
        liveExecutedSteps = []
        liveStepTrace = []
        livePlanSummary = nil
        livePlannedSteps = []
        streamingTextOutput = ""
        let runID = UUID()
        activeRunID = runID
        executionStartedAt = .now
        activeStepStartedAt = .now
        executionPhase = .understanding
        executionProgress = 0.04
        progressCeiling = 0.14
        activeStepRangeStart = 0.24
        activeStepRangeEnd = 0.92
        activeStepSymbol = "sparkles"
        isRunning = true
        statusMessage = String(localized: "Understanding your request…")
        startProgressPulse(for: runID)

        runningTask = Task { [weak self] in
            guard let self else { return }
            do {
                let initialFiles = urls.map { url in
                    let ext = url.pathExtension
                    let type = UTType(filenameExtension: ext) ?? .item
                    return IntentFile(fileURL: url, filename: url.lastPathComponent, type: type)
                }

                // 1. Primary path: Autonomous FoundationModels Tool-Calling Agent (multi-step + multi-turn memory)
                let memorySnapshot = self.recentTurnMemory
                let previousOutputsSnapshot = self.latestOutputFiles
                if let agentResult = try await StudioAgentRunner.run(
                    prompt: trimmed,
                    files: initialFiles,
                    hasVideos: hasVid,
                    hasImages: hasImg,
                    hasAudio: hasAud,
                    hasPDFs: hasPDF,
                    hasTextDocuments: hasTextDoc,
                    recentTurns: memorySnapshot,
                    previousOutputFiles: previousOutputsSnapshot,
                    onProgress: { [weak self] message in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.statusMessage = message
                        }
                    },
                    onPhaseChanged: { [weak self] phase in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.applyPhaseMilestone(phase)
                        }
                    },
                    onStepStarted: { [weak self] label, systemImage in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.beginActiveStep(label: label, systemImage: systemImage)
                        }
                    },
                    onSubProgress: { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.updateSubProgress(fraction)
                        }
                    },
                    onStepCompleted: { [weak self] step in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.recordCompletedStepProgress(step: step)
                        }
                    },
                    onPlanReady: { [weak self] planLine in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.livePlanSummary = planLine
                            self.advanceProgress(to: 0.16, ceiling: 0.23, phase: .planning)
                        }
                    },
                    onPlannedSteps: { [weak self] steps in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.livePlannedSteps = steps
                            self.advanceProgress(to: 0.18, ceiling: 0.24)
                        }
                    },
                    onStreamingText: { [weak self] partial in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeRunID == runID else { return }
                            self.streamingTextOutput = partial
                            if self.executionPhase != .synthesizing {
                                self.applyPhaseMilestone(.synthesizing)
                            }
                            let streamFraction = min(0.95, Double(partial.count) / 900.0)
                            self.updateSubProgress(streamFraction)
                        }
                    }
                ) {
                    try Task.checkCancellation()
                    guard self.activeRunID == runID else { return }
                    await self.completeExecution(with: agentResult, prompt: trimmed, inputFiles: initialFiles, runID: runID)
                    return
                }

                if initialFiles.isEmpty {
                    if let fileFreeAction = StudioNaturalLanguageRouter.routeFileFreeFallback(prompt: trimmed) {
                        guard self.activeRunID == runID else { return }
                        self.livePlannedSteps = [fileFreeAction.shortLabel]
                        self.beginActiveStep(
                            label: fileFreeAction.progressLabel,
                            systemImage: fileFreeAction.stepSymbol,
                            stepIndex: 0,
                            totalStepsOverride: 1
                        )
                        let stepResult = try await Self.execute(
                            action: fileFreeAction,
                            files: [],
                            originalPrompt: trimmed,
                            onSubProgress: { [weak self] fraction in
                                Task { @MainActor [weak self] in
                                    guard let self, self.activeRunID == runID else { return }
                                    self.updateSubProgress(fraction)
                                }
                            }
                        )
                        try Task.checkCancellation()
                        guard self.activeRunID == runID else { return }
                        await self.completeExecution(with: stepResult, prompt: trimmed, inputFiles: [], runID: runID)
                        return
                    }
                    guard self.activeRunID == runID else { return }
                    self.stopProgressPulse()
                    self.errorMessage = String(localized: "Attach a file or try asking to generate a QR code, poster card, or Markdown/PDF document.")
                    self.statusMessage = nil
                    self.executionStartedAt = nil
                    self.resetExecutionProgressState()
                    self.isRunning = false
                    return
                }

                // 2. Deterministic fallback for devices without Apple Intelligence
                let hasZIP = initialFiles.contains { Self.isZIPFile($0) }
                let actions = StudioNaturalLanguageRouter.routePipeline(
                    prompt: trimmed,
                    fileCount: urls.count,
                    hasVideos: hasVid,
                    hasImages: hasImg,
                    hasAudio: hasAud,
                    hasPDFs: hasPDF,
                    hasZIPs: hasZIP
                )
                try Task.checkCancellation()

                var currentFiles = initialFiles
                var finalResult: StudioExecutionResult?
                let totalSteps = actions.count
                self.livePlannedSteps = actions.map(\.shortLabel)

                for (idx, action) in actions.enumerated() {
                    try Task.checkCancellation()
                    guard self.activeRunID == runID else { return }
                    self.beginActiveStep(
                        label: action.progressLabel,
                        systemImage: action.stepSymbol,
                        stepIndex: idx,
                        totalStepsOverride: totalSteps
                    )

                    let stepStart = Date()
                    let stepResult = try await Self.execute(
                        action: action,
                        files: currentFiles,
                        originalPrompt: trimmed,
                        onSubProgress: { [weak self] fraction in
                            Task { @MainActor [weak self] in
                                guard let self, self.activeRunID == runID else { return }
                                self.updateSubProgress(fraction)
                            }
                        }
                    )
                    guard self.activeRunID == runID else { return }
                    let elapsed = max(0.05, Date().timeIntervalSince(stepStart))
                    let completedStep = StudioLiveStep(
                        label: stepResult.actionLabel,
                        detail: stepResult.summary,
                        systemImage: stepResult.systemImage,
                        durationSeconds: elapsed,
                        outputCount: stepResult.outputFiles.count,
                        outputURLs: stepResult.outputFiles.map(\.url)
                    )
                    self.recordCompletedStepProgress(step: completedStep, totalStepsOverride: totalSteps)
                    finalResult = stepResult

                    if idx + 1 < totalSteps, !stepResult.outputFiles.isEmpty {
                        currentFiles = stepResult.outputFiles.map { out in
                            let ext = out.url.pathExtension
                            let type = UTType(filenameExtension: ext) ?? .item
                            return IntentFile(fileURL: out.url, filename: out.filename, type: type)
                        }
                    }
                }

                try Task.checkCancellation()
                guard self.activeRunID == runID else { return }
                if let finalResult {
                    await self.completeExecution(with: finalResult, prompt: trimmed, inputFiles: initialFiles, runID: runID)
                } else {
                    self.stopProgressPulse()
                    self.statusMessage = nil
                    self.resetExecutionProgressState()
                    self.isRunning = false
                }
            } catch is CancellationError {
                guard self.activeRunID == runID else { return }
                self.stopProgressPulse()
                self.statusMessage = nil
                self.resetExecutionProgressState()
                self.isRunning = false
                self.showsSuggestions = !self.hasExecutedInSession
            } catch {
                guard self.activeRunID == runID else { return }
                self.stopProgressPulse()
                self.errorMessage = Self.formattedErrorMessage(for: error)
                self.statusMessage = nil
                self.resetExecutionProgressState()
                self.isRunning = false
            }
        }
    }

    private nonisolated static func formattedErrorMessage(for error: Error) -> String {
        if case let ConversionError.ffmpegFailed(_, detail) = error {
            let base = error.localizedDescription
            if base == String(localized: "FFmpeg conversion failed.") {
                let lastLine = detail
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .last(where: { !$0.isEmpty })
                if let lastLine, !lastLine.isEmpty {
                    let clipped = lastLine.count > 180 ? String(lastLine.prefix(180)) + "…" : lastLine
                    return "\(base) (\(clipped))"
                }
            }
            return base
        }
        return error.localizedDescription
    }

    // MARK: - Intent & Native Engine Execution Bridge

    nonisolated static func execute(
        action: StudioResolvedAction,
        files: [IntentFile],
        originalPrompt: String,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioExecutionResult {
        if action.requiresInputFiles && files.isEmpty {
            throw StudioAdvancedEngineError.missingRequiredFile(String(localized: "at least one file"))
        }
        switch action {
        case let .removeBackground(cropToSubject):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = RemoveImageBackgroundIntent()
            intent.inputFiles = targetFiles
            intent.cropToSubject = cropToSubject
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: saved.isEmpty
                    ? String(localized: "Could not isolate a foreground subject in the provided image(s).")
                    : String(localized: "Removed background from \(saved.count) image(s) as transparent PNG."),
                actionLabel: String(localized: "Remove Background"),
                systemImage: "person.and.background.dotted",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractTextOCR(timestampSeconds):
            let ocrCandidates = files.filter { isImageFile($0) || isVideoFile($0) }
            let targetFiles = Array((ocrCandidates.isEmpty ? files : ocrCandidates).prefix(6))
            var sections: [String] = []
            for (index, file) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let intent = ExtractTextFromMediaIntent()
                intent.inputFile = file
                intent.timestampSeconds = timestampSeconds
                let result = try await intent.perform()
                if file.filename == targetFiles.first?.filename {
                    donate(intent)
                }
                let extracted = (result.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !extracted.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(file.filename) ===\n\(extracted)" : extracted)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No readable text was found.")
                    : (targetFiles.count > 1
                        ? String(localized: "Extracted text from \(sections.count) of \(targetFiles.count) files using Vision OCR.")
                        : String(localized: "Extracted text using on-device Vision OCR.")),
                actionLabel: String(localized: "Vision OCR"),
                systemImage: "text.viewfinder",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .pickBestThumbnail(format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractBestVideoThumbnailIntent()
            intent.inputFile = videoFile
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Selected the highest-scoring thumbnail using Vision Image Aesthetics."),
                actionLabel: String(localized: "AI Best Thumbnail"),
                systemImage: "photo.badge.checkmark",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractMultipleFrames(count, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractMultipleVideoFramesIntent()
            intent.inputFile = videoFile
            intent.frameCount = max(2, min(count, 12))
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) evenly spaced frames."),
                actionLabel: String(localized: "Extract Frames"),
                systemImage: "rectangle.grid.2x2",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .smartCrop(aspectRatio, format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = SmartCropImageIntent()
            intent.inputFiles = targetFiles
            intent.aspectRatio = aspectRatio
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Smart-cropped \(saved.count) image(s) around the main subject."),
                actionLabel: String(localized: "Smart Crop"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .trimVideo(startSeconds, endSeconds):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = TrimVideoClipIntent()
            intent.inputFile = videoFile
            intent.startSeconds = startSeconds
            intent.endSeconds = endSeconds
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Trimmed video from \(String(format: "%.1fs", startSeconds)) to \(String(format: "%.1fs", endSeconds))."),
                actionLabel: String(localized: "Trim Video"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .changeVideoSpeed(speed):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ChangeVideoSpeedIntent()
            intent.inputFile = videoFile
            intent.speed = speed
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Adjusted playback speed to \(String(format: "%.2gx", speed.multiplier))."),
                actionLabel: String(localized: "Video Speed"),
                systemImage: "forward.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .mergeVideoClips:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let intent = MergeVideoClipsIntent()
            intent.inputFiles = targetFiles
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) video clips into a single MP4."),
                actionLabel: String(localized: "Merge Videos"),
                systemImage: "film.stack",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .muteVideo:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let saved = try await StudioNativeMediaOperations.muteVideos(targetFiles, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Removed audio track from \(saved.count) video(s) without re-encoding."),
                actionLabel: String(localized: "Mute Video"),
                systemImage: "speaker.slash.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .muxVideoAndAudio:
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let audioFile = files.first(where: { isAudioFile($0) }) else {
                throw StudioNativeError.missingVideoAndAudioPair
            }
            let saved = try await StudioNativeMediaOperations.muxVideo(videoFile, withAudio: audioFile)
            return StudioExecutionResult(
                summary: String(localized: "Replaced audio track on \(videoFile.filename) with \(audioFile.filename)."),
                actionLabel: String(localized: "Mux Video & Audio"),
                systemImage: "film.stack",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .applyImageFilter(style):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioNativeMediaOperations.applyImageFilter(style, to: targetFiles, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Applied \(style.displayLabel) filter to \(saved.count) image(s)."),
                actionLabel: style.displayLabel,
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .rotateOrFlipImages(degrees, flipHorizontal):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioNativeMediaOperations.rotateOrFlipImages(
                targetFiles,
                clockwiseDegrees: degrees,
                flipHorizontal: flipHorizontal,
                onSubProgress: onSubProgress
            )
            let desc = flipHorizontal
                ? String(localized: "Flipped \(saved.count) image(s) horizontally.")
                : String(localized: "Rotated \(saved.count) image(s) by \(degrees)°.")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: flipHorizontal ? String(localized: "Flip Image") : String(localized: "Rotate Image"),
                systemImage: flipHorizontal ? "arrow.left.and.right.righttriangle.left.righttriangle.right" : "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .resizeImages(resolution, format, quality):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = ResizeAndOptimizeImagesIntent()
            intent.inputFiles = targetFiles
            intent.resolution = resolution
            intent.outputFormat = format
            intent.quality = quality
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Resized and optimized \(saved.count) image(s) to \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Resize & Optimize"),
                systemImage: "arrow.up.left.and.arrow.down.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyPreset(preset):
            let intent = ConvertFilesWithPresetIntent()
            intent.inputFiles = files
            intent.preset = preset
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) file(s) using the selected preset."),
                actionLabel: String(localized: "Preset Convert"),
                systemImage: "slider.horizontal.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .transcribeSpeech(languageCode):
            let mediaCandidates = files.filter { isAudioFile($0) || isVideoFile($0) }
            let targetFiles = Array((mediaCandidates.isEmpty ? [files[0]] : mediaCandidates).prefix(4))
            var sections: [String] = []
            for (index, mediaFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let intent = TranscribeMediaIntent()
                intent.inputFile = mediaFile
                intent.languageCode = languageCode
                let result = try await intent.perform()
                if mediaFile.filename == targetFiles.first?.filename {
                    donate(intent)
                }
                let transcript = (result.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !transcript.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(mediaFile.filename) ===\n\(transcript)" : transcript)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No speech was detected.")
                    : (targetFiles.count > 1
                        ? String(localized: "Transcribed \(sections.count) media file(s) on-device using Apple SpeechAnalyzer.")
                        : String(localized: "Transcribed audio on-device using Apple SpeechAnalyzer.")),
                actionLabel: String(localized: "Speech Transcript"),
                systemImage: "waveform.badge.mic",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .generateSubtitlesSRT(languageCode):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let intent = GenerateVideoSubtitlesIntent()
            intent.inputFile = mediaFile
            intent.languageCode = languageCode
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            let previewText = saved.first.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) }
            return StudioExecutionResult(
                summary: String(localized: "Generated timestamped SRT subtitles on-device."),
                actionLabel: String(localized: "SRT Subtitles"),
                systemImage: "captions.bubble",
                textOutput: previewText,
                outputFiles: saved,
                completedAt: .now
            )

        case let .combineImagesToPDF(documentName):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = CombineImagesToPDFIntent()
            intent.inputFiles = targetFiles
            intent.documentName = documentName
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Combined \(targetFiles.count) image(s) into a multi-page PDF."),
                actionLabel: String(localized: "Images to PDF"),
                systemImage: "doc.richtext",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .stripMetadata(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let intent = StripImageMetadataIntent()
            intent.inputFiles = targetFiles
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Removed GPS location and EXIF metadata from \(saved.count) image(s)."),
                actionLabel: String(localized: "Privacy Scrub"),
                systemImage: "hand.raised.shield",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .compressVideoToTargetSize(targetMB):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = CompressVideoToTargetSizeIntent()
            intent.inputFiles = targetFiles
            intent.targetSizeMB = targetMB
            intent.outputFormat = .mp4
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            let mbStr = targetMB.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(targetMB))" : String(format: "%.1f", targetMB)
            return StudioExecutionResult(
                summary: String(localized: "Compressed \(saved.count) video(s) to target under \(mbStr) MB."),
                actionLabel: String(localized: "Target-Size Compress"),
                systemImage: "arrow.down.right.and.arrow.up.left",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createGIF(resolution, fps, speed):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = CreateGIFFromVideoIntent()
            intent.inputFiles = targetFiles
            intent.resolution = resolution
            intent.frameRate = fps
            intent.playbackSpeed = speed
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) animated GIF(s)."),
                actionLabel: String(localized: "Animated GIF"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .remuxVideo(container):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? files : videoFiles
            let intent = RemuxVideoContainerIntent()
            intent.inputFiles = targetFiles
            intent.targetContainer = container
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Losslessly remuxed \(saved.count) video(s) to \(container.rawValue.uppercased())."),
                actionLabel: String(localized: "Lossless Remux"),
                systemImage: "bolt.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractAudio(format):
            let intent = ExtractAudioIntent()
            intent.inputFiles = files
            intent.outputFormat = format
            intent.audioBitRate = .auto
            intent.audioChannels = .auto
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) \(format.rawValue.uppercased()) audio file(s)."),
                actionLabel: String(localized: "Extract Audio"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .compareFiles:
            if files.count >= 2 {
                let intent = CompareMediaFilesIntent()
                intent.firstFile = files[0]
                intent.secondFile = files[1]
                let result = try await intent.perform()
                donate(intent)
                let summary = result.value ?? ""
                return StudioExecutionResult(
                    summary: summary,
                    actionLabel: String(localized: "Media Comparison"),
                    systemImage: "arrow.left.arrow.right",
                    textOutput: summary,
                    outputFiles: [],
                    completedAt: .now
                )
            }
            let intent = InspectMediaBatchSummaryIntent()
            intent.inputFiles = files
            let result = try await intent.perform()
            donate(intent)
            let summary = result.value ?? ""
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Media Inspection"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: summary,
                outputFiles: [],
                completedAt: .now
            )

        case let .checkCompatibility(targetFormat):
            let intent = CheckFormatCompatibilityIntent()
            intent.inputFile = files[0]
            intent.targetFormat = targetFormat
            let result = try await intent.perform()
            donate(intent)
            let report = result.value ?? ""
            return StudioExecutionResult(
                summary: report,
                actionLabel: String(localized: "Format Compatibility"),
                systemImage: "checkmark.seal.fill",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .inspectBatch:
            let intent = InspectMediaBatchSummaryIntent()
            intent.inputFiles = files
            let result = try await intent.perform()
            donate(intent)
            let summary = result.value ?? ""
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Media Inspection"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: summary,
                outputFiles: [],
                completedAt: .now
            )

        case let .convertMixedBatch(videoFormat, imageFormat, audioFormat):
            let intent = ConvertMixedMediaBatchIntent()
            intent.inputFiles = files
            intent.videoFormat = videoFormat
            intent.imageFormat = imageFormat
            intent.audioFormat = audioFormat
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted mixed batch (\(saved.count) output file(s))."),
                actionLabel: String(localized: "Mixed Batch Convert"),
                systemImage: "square.stack.3d.up.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .renderPDFToImages(format, startPage, endPage):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.renderPDFToImages(
                pdfFile,
                format: format,
                startPage: startPage,
                endPage: endPage
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered \(saved.count) PDF page(s) as \(format.rawValue.uppercased()) images."),
                actionLabel: String(localized: "PDF to Images"),
                systemImage: "photo.on.rectangle.angled",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .mergePDFs:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.count >= 2 ? pdfFiles : files
            let saved = try await StudioAdvancedEngines.mergePDFs(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) PDF documents into one PDF."),
                actionLabel: String(localized: "Merge PDFs"),
                systemImage: "doc.on.doc.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .extractPDFText(startPage, endPage):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = Array((pdfFiles.isEmpty ? [files[0]] : pdfFiles).prefix(6))
            var sections: [String] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let extracted = try await StudioAdvancedEngines.extractPDFText(
                    pdfFile,
                    startPage: startPage,
                    endPage: endPage
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                if !extracted.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(pdfFile.filename) ===\n\(extracted)" : extracted)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No readable text was found in this PDF.")
                    : (targetFiles.count > 1
                        ? String(localized: "Extracted text from \(sections.count) PDF document(s).")
                        : String(localized: "Extracted text from \(targetFiles[0].filename).")),
                actionLabel: String(localized: "PDF Text"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case .compressPDF:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.compressPDF(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Compressed \(saved.count) PDF documents into smaller PDFs.")
                    : String(localized: "Compressed \(targetFiles[0].filename) into a smaller PDF."),
                actionLabel: String(localized: "Compress PDF"),
                systemImage: "arrow.down.right.and.arrow.up.left",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createImageCollage(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createImageCollage(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Created a photo collage from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Photo Collage"),
                systemImage: "rectangle.grid.2x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .watermarkImages(text):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.watermarkImages(targetFiles, text: text)
            return StudioExecutionResult(
                summary: String(localized: "Added watermark to \(saved.count) image(s)."),
                actionLabel: String(localized: "Watermark"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSlideshowVideo(secondsPerPhoto):
            let imageFiles = files.filter { isImageFile($0) }
            let audioFile = files.first(where: { isAudioFile($0) })
            let targetImages = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createSlideshowVideo(
                imageFiles: targetImages,
                audioFile: audioFile,
                secondsPerPhoto: secondsPerPhoto
            )
            let desc = audioFile != nil
                ? String(localized: "Created a 1080p slideshow video from \(targetImages.count) photo(s) with soundtrack.")
                : String(localized: "Created a 1080p slideshow video from \(targetImages.count) photo(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Photo Slideshow"),
                systemImage: "play.rectangle.on.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .mergeAudioClips:
            let audioFiles = files.filter { isAudioFile($0) }
            let targetFiles = audioFiles.count >= 2 ? audioFiles : files
            let saved = try await StudioAdvancedEngines.mergeAudioClips(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) audio clips into one M4A."),
                actionLabel: String(localized: "Merge Audio"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .trimAudio(startSeconds, endSeconds):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let trimmed = try await StudioAdvancedEngines.trimAudio(
                audioFile,
                startSeconds: startSeconds,
                endSeconds: endSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Trimmed audio from \(String(format: "%.1fs", trimmed.start)) to \(String(format: "%.1fs", trimmed.end))."),
                actionLabel: String(localized: "Trim Audio"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: [trimmed.output],
                completedAt: .now
            )

        case let .rotateVideo(degrees):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.rotateVideo(videoFile, clockwiseDegrees: degrees))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rotated \(saved.count) videos by \(degrees)°.")
                    : String(localized: "Rotated \(targetFiles[0].filename) by \(degrees)°."),
                actionLabel: String(localized: "Rotate Video"),
                systemImage: "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .extractPDFPages(startPage, endPage, splitIndividually):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.extractPDFPages(
                pdfFile,
                startPage: startPage,
                endPage: endPage,
                splitIndividually: splitIndividually
            )
            let label = splitIndividually ? String(localized: "Split PDF") : String(localized: "Extract PDF Pages")
            let desc = splitIndividually
                ? String(localized: "Split \(pdfFile.filename) into \(saved.count) separate PDF file(s).")
                : String(localized: "Extracted selected pages from \(pdfFile.filename).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: label,
                systemImage: "doc.on.doc",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createZIPArchive(archiveName):
            let saved = try await StudioAdvancedEngines.createZIPArchive(files, archiveName: archiveName)
            return StudioExecutionResult(
                summary: String(localized: "Bundled \(files.count) file(s) into \(saved.filename)."),
                actionLabel: String(localized: "ZIP Archive"),
                systemImage: "doc.zipper",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .padImagesToAspectRatio(aspectRatio, backgroundStyle):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.padImagesToAspectRatio(
                targetFiles,
                aspectRatio: aspectRatio,
                backgroundStyle: backgroundStyle
            )
            return StudioExecutionResult(
                summary: String(localized: "Fitted \(saved.count) image(s) to \(aspectRatio) with \(backgroundStyle) canvas."),
                actionLabel: String(localized: "Fit Canvas"),
                systemImage: "aspectratio",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .adjustAudioVolume(volumeMultiplier, fadeInSeconds, fadeOutSeconds):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.adjustAudioVolume(
                audioFile,
                volumeMultiplier: volumeMultiplier,
                fadeInSeconds: fadeInSeconds,
                fadeOutSeconds: fadeOutSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Adjusted audio volume and fades for \(audioFile.filename)."),
                actionLabel: String(localized: "Audio Mix"),
                systemImage: "speaker.wave.3.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .blurFacesInImages(mosaic):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.blurFacesInImages(targetFiles, mosaic: mosaic)
            let styleLabel = mosaic ? String(localized: "Face Mosaic") : String(localized: "Face Blur")
            let summaryText = res.totalFacesDetected == 0
                ? String(localized: "No faces were detected in the provided image(s).")
                : String(localized: "Anonymized \(res.totalFacesDetected) face(s) across \(res.outputs.count) image(s).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: styleLabel,
                systemImage: "eye.slash.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .scanBarcodes:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let text = try await StudioAdvancedEngines.scanBarcodes(targetFiles)
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "No QR codes or barcodes were detected.")
                    : String(localized: "Decoded QR / barcode content using Vision."),
                actionLabel: String(localized: "QR & Barcode Scan"),
                systemImage: "qrcode.viewfinder",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .generateQRCode(content):
            let saved = try StudioAdvancedEngines.generateQRCode(content: content)
            return StudioExecutionResult(
                summary: String(localized: "Generated a high-resolution QR code PNG."),
                actionLabel: String(localized: "QR Code"),
                systemImage: "qrcode",
                textOutput: content,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createVideoStoryboard(frameCount, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createVideoStoryboard(
                videoFile,
                frameCount: frameCount,
                format: format
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(frameCount)-frame storyboard grid from \(videoFile.filename)."),
                actionLabel: String(localized: "Video Storyboard"),
                systemImage: "rectangle.grid.3x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .captureVideoFrameAt(timestampSeconds, format):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let intent = ExtractVideoFrameIntent()
            intent.inputFile = videoFile
            intent.timestampSeconds = max(0, timestampSeconds)
            intent.outputFormat = format
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value.map { [$0] } ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Captured frame at \(String(format: "%.1fs", max(0, timestampSeconds))) as \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Capture Frame"),
                systemImage: "camera.viewfinder",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .modifyPDFPages(reverseOrder, removePageNumber):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.modifyPDFPages(
                pdfFile,
                reverseOrder: reverseOrder,
                removePageNumber: removePageNumber
            )
            let label = reverseOrder ? String(localized: "Reverse PDF") : String(localized: "Edit PDF Pages")
            let desc = reverseOrder
                ? String(localized: "Reversed the page order of \(pdfFile.filename).")
                : String(localized: "Updated pages in \(pdfFile.filename).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: label,
                systemImage: "doc.badge.gearshape",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .readTextDocument(searchQuery, startLine, lineCount):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = Array((textFiles.isEmpty ? [files[0]] : textFiles).prefix(6))
            var sections: [String] = []
            for (index, textFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let content = try StudioAdvancedEngines.readTextFileExcerpt(
                    textFile,
                    searchQuery: searchQuery,
                    startLine: startLine,
                    lineCount: lineCount
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                if !content.isEmpty {
                    sections.append(targetFiles.count > 1 ? "=== \(textFile.filename) ===\n\(content)" : content)
                }
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let text = sections.joined(separator: "\n\n")
            return StudioExecutionResult(
                summary: text.isEmpty
                    ? String(localized: "The selected text file is empty.")
                    : (targetFiles.count > 1
                        ? String(localized: "Read \(sections.count) text document(s) (\(text.count) characters).")
                        : String(localized: "Read \(targetFiles[0].filename) (\(text.count) characters).")),
                actionLabel: String(localized: "Read Document"),
                systemImage: "doc.plaintext",
                textOutput: text,
                outputFiles: [],
                completedAt: .now
            )

        case let .extractColorPalette(colorCount):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractColorPalette(imageFile, colorCount: colorCount)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.hexList.count) dominant colors from \(imageFile.filename)."),
                actionLabel: String(localized: "Color Palette"),
                systemImage: "paintpalette.fill",
                textOutput: res.hexList.joined(separator: "  "),
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .reframeVideo(aspectRatio, backgroundStyle):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.reframeVideo(
                    videoFile,
                    aspectRatio: aspectRatio,
                    backgroundStyle: backgroundStyle
                ))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Reframed \(saved.count) videos to \(aspectRatio) with \(backgroundStyle) background.")
                    : String(localized: "Reframed \(targetFiles[0].filename) to \(aspectRatio) with \(backgroundStyle) background."),
                actionLabel: String(localized: "Reframe Video"),
                systemImage: "aspectratio.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .watermarkPDF(text):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.watermarkPDF(pdfFile, text: text))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Stamped watermark across \(saved.count) PDF documents.")
                    : String(localized: "Stamped watermark across every page of \(targetFiles[0].filename)."),
                actionLabel: String(localized: "PDF Watermark"),
                systemImage: "doc.badge.gearshape",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createWaveformVideo(title):
            let audioFile = files.first(where: { isAudioFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createWaveformPosterVideo(audioFile, title: title)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p audio waveform video from \(audioFile.filename)."),
                actionLabel: String(localized: "Waveform Video"),
                systemImage: "waveform.circle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .mixBackgroundMusic(musicVolume):
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let audioFile = files.first(where: { isAudioFile($0) }) else {
                throw StudioNativeError.missingVideoAndAudioPair
            }
            let saved = try await StudioAdvancedEngines.mixBackgroundMusic(
                videoFile: videoFile,
                audioFile: audioFile,
                musicVolume: musicVolume
            )
            return StudioExecutionResult(
                summary: String(localized: "Mixed \(audioFile.filename) as background music onto \(videoFile.filename) while keeping original audio."),
                actionLabel: String(localized: "Mix BGM"),
                systemImage: "music.note.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .replaceImageBackgroundColor(hexColor):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.replaceImageBackgroundColor(targetFiles, hexColor: hexColor)
            return StudioExecutionResult(
                summary: String(localized: "Replaced background with \(hexColor) on \(saved.count) image(s)."),
                actionLabel: String(localized: "Solid Background"),
                systemImage: "person.crop.square.filled.and.at.rectangle",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .rotatePDFPages(degrees):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.rotatePDFPages(pdfFile, clockwiseDegrees: degrees))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Rotated all pages of \(saved.count) PDF documents by \(degrees)°.")
                    : String(localized: "Rotated all pages of \(targetFiles[0].filename) by \(degrees)°."),
                actionLabel: String(localized: "Rotate PDF"),
                systemImage: "rotate.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSideBySideComparison(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createSideBySideComparison(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Created a before/after side-by-side comparison image."),
                actionLabel: String(localized: "Side-by-Side Compare"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createGradientPoster(title, subtitle, aspectRatio, theme):
            let saved = try StudioAdvancedEngines.createGradientPosterImage(
                title: title,
                subtitle: subtitle,
                aspectRatio: aspectRatio,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(aspectRatio) \(theme) poster card PNG."),
                actionLabel: String(localized: "Poster Card"),
                systemImage: "rectangle.portrait.on.rectangle.portrait.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .loopVideo(repeatCount):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.loopVideo(videoFile, repeatCount: repeatCount)
            return StudioExecutionResult(
                summary: String(localized: "Looped \(videoFile.filename) \(max(2, min(repeatCount, 10)))× seamlessly."),
                actionLabel: String(localized: "Loop Video"),
                systemImage: "repeat",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .classifyImages:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let description = try await StudioAdvancedEngines.classifyImages(targetFiles)
            return StudioExecutionResult(
                summary: description.isEmpty
                    ? String(localized: "Could not classify objects in the provided image(s).")
                    : String(localized: "Analyzed visual scenes in \(targetFiles.count) image(s) using on-device Vision."),
                actionLabel: String(localized: "Vision Scene Analysis"),
                systemImage: "eye.fill",
                textOutput: description,
                outputFiles: [],
                completedAt: .now
            )

        case .createAppIconSet:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createAppIconSet(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Generated multi-size App Icon & Favicon PNG set (1024px down to 16px) in \(saved.filename)."),
                actionLabel: String(localized: "App Icon Set"),
                systemImage: "app.badge.checkmark",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .addVideoTextOverlay(text, position):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.addVideoTextOverlay(
                videoFile,
                text: text,
                position: position
            )
            return StudioExecutionResult(
                summary: String(localized: "Added text overlay to \(videoFile.filename) at \(position)."),
                actionLabel: String(localized: "Video Text Overlay"),
                systemImage: "textformat.abc",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .stitchImagesVertically(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.stitchImagesVertically(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Stitched \(targetFiles.count) image(s) vertically into one long \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Vertical Stitch"),
                systemImage: "rectangle.split.1x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .encryptPDF(password):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.encryptPDF(pdfFile, password: password))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Password-protected \(saved.count) PDF documents with AES-256 encryption.")
                    : String(localized: "Password-protected \(targetFiles[0].filename) with AES-256 encryption."),
                actionLabel: String(localized: "Lock PDF"),
                systemImage: "lock.doc.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createRingtoneM4R(startSeconds, durationSeconds):
            let mediaFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.createRingtoneM4R(
                mediaFile,
                startSeconds: startSeconds,
                durationSeconds: durationSeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(String(format: "%.1fs", res.duration)) iPhone ringtone (.m4r) starting at \(String(format: "%.1fs", res.start))."),
                actionLabel: String(localized: "iPhone Ringtone"),
                systemImage: "bell.and.waves.left.and.right.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createScreenshotMockup(theme):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createScreenshotMockup(targetFiles, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Framed \(saved.count) screenshot(s) in a \(theme) presentation mockup."),
                actionLabel: String(localized: "Mockup Frame"),
                systemImage: "macwindow.on.rectangle",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .batchRenameFiles(prefix, suffix, startNumber, lowercaseSlug):
            let saved = try await StudioAdvancedEngines.batchRenameFiles(
                files,
                prefix: prefix,
                suffix: suffix,
                startNumber: startNumber,
                lowercaseSlug: lowercaseSlug
            )
            return StudioExecutionResult(
                summary: String(localized: "Renamed \(saved.count) file(s) cleanly."),
                actionLabel: String(localized: "Batch Rename"),
                systemImage: "pencil.and.list.clipboard",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .decryptPDF(password):
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.decryptPDF(pdfFile, password: password))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Unlocked \(saved.count) PDF documents and saved unprotected copies.")
                    : String(localized: "Unlocked \(targetFiles[0].filename) and saved an unprotected PDF copy."),
                actionLabel: String(localized: "Unlock PDF"),
                systemImage: "lock.open.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .splitVideoIntoEqualClips(segmentCount):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.splitVideoIntoEqualClips(videoFile, segmentCount: segmentCount)
            return StudioExecutionResult(
                summary: String(localized: "Split \(videoFile.filename) into \(saved.count) equal-length MP4 clip(s)."),
                actionLabel: String(localized: "Split Video"),
                systemImage: "rectangle.split.3x1.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createImageContactSheetPDF(columns):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createImageContactSheetPDF(targetFiles, columns: columns)
            return StudioExecutionResult(
                summary: String(localized: "Created a \(columns)×\(columns) multi-up photo contact-sheet PDF from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Contact Sheet PDF"),
                systemImage: "square.grid.2x2.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .synthesizeSpeechAudio(text, languageCode):
            let saved = try await StudioAdvancedEngines.synthesizeSpeechAudio(
                text: text,
                languageCode: languageCode
            )
            return StudioExecutionResult(
                summary: String(localized: "Synthesized on-device spoken voiceover audio (\(saved.filename))."),
                actionLabel: String(localized: "Voiceover Audio"),
                systemImage: "waveform.and.person.filled",
                textOutput: text,
                outputFiles: [saved],
                completedAt: .now
            )

        case .computeFileChecksums:
            let report = try await StudioAdvancedEngines.computeFileChecksums(files)
            return StudioExecutionResult(
                summary: String(localized: "Computed SHA-256 checksums for \(files.count) file(s)."),
                actionLabel: String(localized: "SHA-256 Checksum"),
                systemImage: "number.square.fill",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .inspectPhotoEXIF:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let report = try await StudioAdvancedEngines.inspectPhotoEXIFMetadata(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Inspected camera EXIF, exposure, and GPS details for \(targetFiles.count) photo(s)."),
                actionLabel: String(localized: "Photo EXIF Details"),
                systemImage: "camera.aperture",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .createPrivacySafeImages(mosaicFaces):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.createPrivacySafeImages(targetFiles, mosaicFaces: mosaicFaces)
            return StudioExecutionResult(
                summary: String(localized: "Protected \(res.outputs.count) photo(s): anonymized \(res.facesDetected) face(s), redacted \(res.redactedTextRegions) sensitive text region(s), and scrubbed all GPS/EXIF metadata."),
                actionLabel: String(localized: "Privacy Shield"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .proAutoEnhanceImages:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.proAutoEnhanceImages(targetFiles)
            let desc = res.leveledCount > 0
                ? String(localized: "Auto-leveled \(res.leveledCount) photo(s) and enhanced exposure, color, and clarity on GPU.")
                : String(localized: "Enhanced exposure, white balance, and clarity on GPU for \(res.outputs.count) photo(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Pro Auto-Enhance"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .enhanceVoiceClarity:
            let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.enhanceVoiceClarity(target)
            return StudioExecutionResult(
                summary: String(localized: "Enhanced spoken voice clarity and normalized loudness (\(String(format: "%+.1f dB", res.appliedGainDB)))."),
                actionLabel: String(localized: "Voice Clarity"),
                systemImage: "waveform.badge.mic",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .trimImageMargins:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.trimWhitespaceMargins(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Auto-trimmed uniform outer margins on \(res.trimmedCount) of \(res.outputs.count) image(s)."),
                actionLabel: String(localized: "Auto-Trim Margins"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzePhotoQuality:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let report = try await StudioAdvancedEngines.analyzePhotoQualityWithVision(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Evaluated \(targetFiles.count) photo(s) with Apple Vision Aesthetics & Horizon analysis."),
                actionLabel: String(localized: "Vision Quality Report"),
                systemImage: "sparkles.rectangle.stack",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .separateImageSubjects:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.separateForegroundSubjects(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Separated \(res.subjectCount) foreground subject(s) into \(res.outputs.count) transparent PNG file(s) with Vision."),
                actionLabel: String(localized: "Separate Subjects"),
                systemImage: "square.on.square.dashed",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzeAudioSpectrum:
            let targetFiles = files.filter { isAudioFile($0) || isVideoFile($0) }
            let resolved = targetFiles.isEmpty ? files : targetFiles
            let report = try await StudioAdvancedEngines.analyzeAudioLoudnessAndSpectrum(resolved)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed LUFS loudness, True Peak, and 3-band vDSP FFT spectrum for \(resolved.count) file(s)."),
                actionLabel: String(localized: "Audio Loudness & Spectrum"),
                systemImage: "waveform.path.ecg",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .convertDocumentToMarkdown:
            let targetFiles = files.filter { isImageFile($0) || isPDFFile($0) }
            let resolved = targetFiles.isEmpty ? files : targetFiles
            let res = try await StudioModernAppleEngines.convertDocumentToMarkdown(resolved)
            var detailParts: [String] = []
            if res.tableCount > 0 { detailParts.append(String(localized: "\(res.tableCount) table(s)")) }
            if res.listCount > 0 { detailParts.append(String(localized: "\(res.listCount) list(s)")) }
            let extra = detailParts.isEmpty ? "" : " (\(detailParts.joined(separator: ", ")))"
            return StudioExecutionResult(
                summary: String(localized: "Reconstructed structured Markdown document using Vision Document Recognition\(extra)."),
                actionLabel: String(localized: "Structured Document → Markdown"),
                systemImage: "doc.richtext",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .translateFileWithAppleTranslation(targetLanguage, bilingualSubtitles):
            let res = try await StudioModernAppleEngines.translateFileOnDevice(
                files,
                targetLanguageCode: targetLanguage,
                bilingualSubtitles: bilingualSubtitles,
                onSubProgress: onSubProgress
            )
            let engineLabel = res.usedAppleTranslation ? "Apple Translation" : "Apple Intelligence"
            let actionTitle = bilingualSubtitles
                ? String(localized: "Bilingual Subtitles (.srt)")
                : String(localized: "On-Device Translation")
            let summaryText = bilingualSubtitles
                ? String(localized: "Created dual-language subtitles (\(res.segmentCount) cues) on-device with \(engineLabel).")
                : String(localized: "Translated \(res.segmentCount) section(s) on-device with \(engineLabel).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: actionTitle,
                systemImage: "translate",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateImagePlaygroundArt(concept, style):
            let refImg = files.first { isImageFile($0) }
            let out = try await StudioModernAppleEngines.generateImagePlaygroundArt(
                prompt: concept,
                style: style,
                referenceImageFile: refImg
            )
            return StudioExecutionResult(
                summary: refImg != nil
                    ? String(localized: "Remixed photo with Apple Intelligence Image Playground.")
                    : String(localized: "Generated artwork on-device with Apple Intelligence Image Playground."),
                actionLabel: String(localized: "Image Playground"),
                systemImage: "wand.and.stars",
                textOutput: nil,
                outputFiles: [out],
                completedAt: .now
            )

        case .tagContentWithAppleIntelligence:
            let res = try await StudioModernAppleEngines.tagContentWithAppleIntelligence(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.topics.count) topic(s) and \(res.tags.count) tag(s) with Apple Intelligence Content Tagging."),
                actionLabel: String(localized: "Semantic Content Tagging"),
                systemImage: "tag.fill",
                textOutput: res.report,
                outputFiles: [],
                completedAt: .now
            )

        case .extractStructuredDocumentJSON:
            let res = try await StudioModernAppleEngines.extractStructuredDocumentJSON(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.fieldCount) structured field(s) into \(res.output.filename)."),
                actionLabel: String(localized: "Structured Data (JSON)"),
                systemImage: "curlybraces.square.fill",
                textOutput: res.report,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateMediaChaptersAndBrief:
            let res = try await StudioModernAppleEngines.generateMediaChaptersAndBrief(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(res.chapterCount) timestamped chapter(s) and brief in \(res.output.filename)."),
                actionLabel: String(localized: "Chapters & Brief"),
                systemImage: "list.bullet.rectangle.portrait.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyStudioPortraitBackdrop(style):
            let outputs = try await StudioModernAppleEngines.applyStudioPortraitBackdrop(files, style: style)
            return StudioExecutionResult(
                summary: String(localized: "Applied studio lighting backdrop to \(outputs.count) photo(s) using Vision Instance Mask."),
                actionLabel: String(localized: "Studio Lighting Backdrop"),
                systemImage: "light.max",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .compareDocumentsWithAI:
            let res = try await StudioModernAppleEngines.compareDocumentsWithAI(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Compared \(files.count) documents and found \(res.diffCount) key difference(s) in \(res.output.filename)."),
                actionLabel: String(localized: "AI Document Comparison"),
                systemImage: "doc.on.doc.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .applySelectiveColorPop:
            let outputs = try await StudioModernAppleEngines.applySelectiveColorPop(files)
            return StudioExecutionResult(
                summary: String(localized: "Kept foreground subject in color over a monochrome backdrop for \(outputs.count) photo(s)."),
                actionLabel: String(localized: "Selective Color Pop"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .auditDocumentRisksAndActions:
            let res = try await StudioModernAppleEngines.auditDocumentRisksAndActions(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Audited document: \(res.riskCount) risk(s) and \(res.actionCount) action item(s) saved to \(res.output.filename)."),
                actionLabel: String(localized: "Document Risk Audit"),
                systemImage: "checklist.checked",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSocialCropPack:
            let outputs = try await StudioModernAppleEngines.generateSocialCropPack(files)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(outputs.count) smart-framed social crop(s) (1:1, 4:5, 9:16, 16:9)."),
                actionLabel: String(localized: "Social Crop Pack"),
                systemImage: "aspectratio",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case let .draftShareMessage(toneHint):
            let res = try await StudioModernAppleEngines.draftReplyOrShareMessage(files, toneHint: toneHint, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Drafted ready-to-send message: \(res.subject)"),
                actionLabel: String(localized: "AI Share Draft"),
                systemImage: "envelope.badge.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .enhanceCleanDocumentScan(monochrome):
            let res = try await StudioModernAppleEngines.enhanceCleanDocumentScan(files, monochrome: monochrome)
            return StudioExecutionResult(
                summary: String(localized: "Enhanced \(res.outputs.count) clean document scan(s) (\(res.rectifiedCount) perspective-rectified)."),
                actionLabel: String(localized: "Clean Document Scan"),
                systemImage: "doc.viewfinder.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .extractCalendarEventFromContent:
            let res = try await StudioModernAppleEngines.extractCalendarEventFromContent(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: res.summary,
                actionLabel: String(localized: "Calendar Event"),
                systemImage: "calendar.badge.plus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateSmartVideoThumbnailPack(count):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let outputs = try await StudioModernAppleEngines.generateSmartVideoThumbnailPack(videoFile, count: count, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Selected \(outputs.count) sharpest hero thumbnail(s) using Vision AI."),
                actionLabel: String(localized: "Smart Thumbnail Pack"),
                systemImage: "photo.stack.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .generateInteractiveStudySheetHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveStudySheetHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive study guide '\(res.title)' with \(res.cardCount) flashcards and \(res.quizCount) quiz questions."),
                actionLabel: String(localized: "Interactive Study Guide"),
                systemImage: "graduationcap.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyCinematicDepthFocus(blurRadius):
            let outputs = try await StudioModernAppleEngines.applyCinematicDepthFocus(files, blurRadius: blurRadius)
            return StudioExecutionResult(
                summary: String(localized: "Applied cinematic depth bokeh to \(outputs.count) photo(s)."),
                actionLabel: String(localized: "Cinematic Depth Focus"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case let .generateDepthCoverPoster(headline, subtitle):
            let outputs = try await StudioModernAppleEngines.generateDepthCoverPoster(
                files,
                customHeadline: headline,
                customSubtitle: subtitle,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Created \(outputs.count) depth-layered editorial cover poster(s)."),
                actionLabel: String(localized: "Depth-Layered Cover Poster"),
                systemImage: "magazine.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .generateInteractiveBriefingHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveBriefingHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive briefing '\(res.title)' with \(res.metricCount) KPIs and \(res.actionCount) action items."),
                actionLabel: String(localized: "Interactive Executive Briefing"),
                systemImage: "safari.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateProductStudioPackshot(style):
            let outputs = try await StudioModernAppleEngines.generateProductStudioPackshot(
                files,
                style: style,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered \(outputs.count) product studio packshot(s) with grounded shadow."),
                actionLabel: String(localized: "Product Studio Packshot"),
                systemImage: "shippingbox.fill",
                textOutput: nil,
                outputFiles: outputs,
                completedAt: .now
            )

        case .extractExpenseLedgerCSV:
            let res = try await StudioModernAppleEngines.extractExpenseLedgerCSV(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.entryCount) receipt/invoice entry(s) into an expense ledger CSV."),
                actionLabel: String(localized: "Expense Ledger CSV"),
                systemImage: "tablecells.fill",
                textOutput: res.markdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createAudiogramQuoteVideo:
            let res = try await StudioModernAppleEngines.createAudiogramQuoteVideo(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered animated audiogram quote video '\(res.headline)'."),
                actionLabel: String(localized: "Audiogram Quote Video"),
                systemImage: "waveform.and.magnifyingglass",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveDataDashboardHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveDataDashboardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive data dashboard '\(res.title)' (\(res.rowCount) rows · \(res.colCount) cols)."),
                actionLabel: String(localized: "Interactive Data Dashboard"),
                systemImage: "chart.bar.xaxis",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateTravelPhotoJournalHTML:
            let res = try await StudioModernAppleEngines.generateTravelPhotoJournalHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built travel photo journal '\(res.title)' (\(res.photoCount) photos · \(res.gpsStopCount) GPS stops)."),
                actionLabel: String(localized: "Travel Photo Journal"),
                systemImage: "map.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateBrandColorSystemHTML:
            let res = try await StudioModernAppleEngines.generateBrandColorSystemHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built brand color system '\(res.paletteName)' (\(res.hexCodes.joined(separator: " · ")))."),
                actionLabel: String(localized: "Brand Color System"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractivePodcastShowNotesHTML:
            let res = try await StudioModernAppleEngines.generateInteractivePodcastShowNotesHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive show notes '\(res.title)' (\(res.chapterCount) chapters)."),
                actionLabel: String(localized: "Podcast Show Notes"),
                systemImage: "mic.badge.waveform.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveVideoStoryboardHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveVideoStoryboardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive storyboard '\(res.title)' across \(res.sceneCount) scenes."),
                actionLabel: String(localized: "Vision Video Storyboard"),
                systemImage: "film.stack.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateUIDesignAuditHTML:
            let res = try await StudioModernAppleEngines.generateUIDesignAuditHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Audited '\(res.title)' (\(res.aaPassCount)/\(res.tokenCount) WCAG AA+ color tokens)."),
                actionLabel: String(localized: "UI Design Audit"),
                systemImage: "slider.horizontal.2.rectangle.and.arrow.trianglehead.2.clockwise.rotate.90",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .extractSoundEventHighlightClip(let targetSoundHint):
            let res = try await StudioModernAppleEngines.extractSoundEventHighlightClip(files, targetSoundHint: targetSoundHint, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted peak '\(res.topEvent)' highlight clip starting at \(String(format: "%.1fs", res.startSeconds))."),
                actionLabel: String(localized: "Sound Event Highlight"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: res.report,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpatialParallaxCardHTML:
            let res = try await StudioModernAppleEngines.generateSpatialParallaxCardHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive 3D spatial depth card '\(res.title)'."),
                actionLabel: String(localized: "3D Spatial Photo Card"),
                systemImage: "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveKnowledgeGraphHTML:
            let res = try await StudioModernAppleEngines.generateInteractiveKnowledgeGraphHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' with \(res.nodeCount) concepts and \(res.edgeCount) links."),
                actionLabel: String(localized: "Interactive Knowledge Graph"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpokenAudioBriefing:
            let res = try await StudioModernAppleEngines.generateSpokenAudioBriefing(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created playable AI audio briefing '\(res.title)'."),
                actionLabel: String(localized: "AI Audio Briefing"),
                systemImage: "headphones.circle.fill",
                textOutput: res.scriptMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateSpatial3DUSDZ:
            let res = try await StudioNextGenAppleEngines.generateSpatial3DUSDZ(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Crafted interactive 3D AR spatial model '\(res.title)' (.usdz)."),
                actionLabel: String(localized: "3D AR Spatial Model"),
                systemImage: "arkit",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateTwoHostAIPodcast:
            let res = try await StudioNextGenAppleEngines.generateTwoHostAIPodcast(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Produced two-host AI podcast '\(res.title)' (\(res.turnCount) dialogue turns)."),
                actionLabel: String(localized: "Two-Host AI Podcast"),
                systemImage: "person.2.wave.2.fill",
                textOutput: res.transcriptMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateGeospatialRouteGPX:
            let res = try await StudioNextGenAppleEngines.generateGeospatialRouteGPX(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' across \(res.stopCount) GPS stop(s) (\(String(format: "%.1f", res.totalDistanceKM)) km)."),
                actionLabel: String(localized: "GPS Route Atlas"),
                systemImage: "map.fill",
                textOutput: res.summaryMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateCodeArchitectureBlueprintHTML:
            let res = try await StudioNextGenAppleEngines.generateCodeArchitectureBlueprintHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Mapped '\(res.title)' (\(res.symbolCount) symbols, \(res.importCount) imports)."),
                actionLabel: String(localized: "Code Architecture Blueprint"),
                systemImage: "cpu.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .vectorizeImageToSVG(colorLayers):
            let res = try await StudioUltraAppleEngines.vectorizeImageToSVG(files, colorLayers: colorLayers, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Vectorized '\(res.title)' into crisp scalable SVG (\(res.pathCount) Bézier paths across \(res.layerCount) color layers)."),
                actionLabel: String(localized: "Scalable SVG Vector"),
                systemImage: "scribble.variable",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .publishEBookEPUB:
            let res = try await StudioUltraAppleEngines.publishEBookEPUB(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Published Apple Books eBook '\(res.title)' (\(res.chapterCount) chapters · \(res.wordCount) words)."),
                actionLabel: String(localized: "Apple Books eBook"),
                systemImage: "book.closed.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .extractCinematicLUT:
            let res = try await StudioUltraAppleEngines.extractCinematicLUT(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Synthesized 17×17×17 3D film LUT '\(res.lookName)' (.cube)."),
                actionLabel: String(localized: "3D Film Color LUT"),
                systemImage: "cube.fill",
                textOutput: res.summaryMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .applyColorLUT(intensity):
            let res = try await StudioUltraAppleEngines.applyColorLUT(files, intensity: intensity, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Graded photo with 3D color LUT '\(res.lookName)' on Metal GPU."),
                actionLabel: String(localized: "3D LUT Color Grade"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createBeatSyncedVisualizerVideo:
            let res = try await StudioUltraAppleEngines.createBeatSyncedVisualizerVideo(files, onSubProgress: onSubProgress)
            let bpmBadge = res.bpm > 0 ? " (\(res.bpm) BPM)" : ""
            return StudioExecutionResult(
                summary: String(localized: "Rendered 32-band Accelerate FFT visualizer '\(res.headline)'\(bpmBadge)."),
                actionLabel: String(localized: "Beat Spectrum Visualizer"),
                systemImage: "waveform.circle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateInteractiveKanbanHTML:
            let res = try await StudioUltraAppleEngines.generateInteractiveKanbanHTML(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Created interactive Kanban board '\(res.title)' (\(res.cardCount) actionable cards)."),
                actionLabel: String(localized: "Interactive Kanban Board"),
                systemImage: "rectangle.split.3x1.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .transcribeAudioToMIDI:
            let res = try await StudioQuantumAppleEngines.transcribeAudioToMIDI(files, onSubProgress: onSubProgress)
            let chordLine = res.chords.isEmpty ? "" : "\nChords: \(res.chords.joined(separator: " → "))"
            return StudioExecutionResult(
                summary: String(localized: "Transcribed \(res.noteCount) MIDI notes in \(res.keyName) (~ \(res.bpm) BPM)."),
                actionLabel: String(localized: "Audio to MIDI Score"),
                systemImage: "pianokeys.inverse",
                textOutput: "Key: \(res.keyName) · Tempo: \(res.bpm) BPM · Notes: \(res.noteCount)\(chordLine)",
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .renderMIDIToAudio(timbre):
            let res = try await StudioQuantumAppleEngines.renderMIDIToAudio(files, timbre: timbre, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Synthesized studio audio (\(res.noteCount) notes, \(String(format: "%.1fs", res.durationSeconds)))."),
                actionLabel: String(localized: "MIDI Studio Audio"),
                systemImage: "music.note",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .separateAudioStems(mode):
            let res = try await StudioQuantumAppleEngines.separateAudioStems(files, mode: mode, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Separated \(res.modeLabel) via Accelerate vDSP STFT (\(res.outputs.count) stem track(s))."),
                actionLabel: String(localized: "Vocal & Instrumental Stems"),
                systemImage: "slider.vertical.3",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .renderSpatial3DAudio(preset):
            let res = try await StudioQuantumAppleEngines.renderSpatial3DAudio(files, preset: preset, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered immersive '\(res.presetTitle)' HRTF binaural spatial audio (.m4a)."),
                actionLabel: String(localized: "Spatial 3D Audio"),
                systemImage: "airpodsmax",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createDepthParallaxVideo(motionStyle):
            let res = try await StudioQuantumAppleEngines.createDepthParallaxVideo(files, motionStyle: motionStyle, onSubProgress: onSubProgress)
            let label = res.isBeforeAfterWipe ? String(localized: "Before/After Wipe Video") : String(localized: "2.5D Depth-Parallax Video")
            let sum = res.isBeforeAfterWipe
                ? String(localized: "Rendered Vision-aligned Before & After liquid wipe reveal video (.mp4).")
                : String(localized: "Rendered 2.5D neural depth-parallax motion video (.mp4) with Vision subject separation.")
            return StudioExecutionResult(
                summary: sum,
                actionLabel: label,
                systemImage: res.isBeforeAfterWipe ? "rectangle.split.2x1.fill" : "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .generateFontSpecimenStudio:
            let res = try await StudioQuantumAppleEngines.generateFontSpecimenStudio(files, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Built interactive CoreText Type Specimen for '\(res.familyName)' (\(res.glyphCount) glyphs)."),
                actionLabel: String(localized: "CoreText Type Specimen"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .synthesizeMultiDocumentResearchMatrix:
            let res = try await StudioQuantumAppleEngines.synthesizeMultiDocumentResearchMatrix(files, userPrompt: originalPrompt, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Cross-checked \(res.documentCount) documents with \(res.findingCount) cited findings."),
                actionLabel: String(localized: "Cited Research Matrix"),
                systemImage: "doc.text.magnifyingglass",
                textOutput: res.summaryText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateHapticPatternAHAP(preset):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.generateHapticPatternAHAP(target, preset: preset, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Generated \(res.presetLabel) CoreHaptics pattern with \(res.transientCount) transient hits & \(res.continuousCount) bass swells (.ahap)."),
                actionLabel: String(localized: "CoreHaptics Pattern"),
                systemImage: "iphone.radiowaves.left.and.right",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .createDynamicAppearanceWallpaperHEIC:
            let res = try await StudioPrismAppleEngines.createDynamicAppearanceWallpaperHEIC(files, onSubProgress: onSubProgress)
            let summary = res.synthesizedDark
                ? String(localized: "Synthesized twilight Dark variant & packaged dynamic Light/Dark wallpaper (\(res.width)×\(res.height), .heic).")
                : String(localized: "Combined Light & Dark photos into a macOS Dynamic Appearance Wallpaper (\(res.width)×\(res.height), .heic).")
            return StudioExecutionResult(
                summary: summary,
                actionLabel: String(localized: "Dynamic Wallpaper"),
                systemImage: "sun.horizon.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .analyzeBodyPoseBiomechanics(style):
            guard let target = files.first(where: { isImageFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.analyzeBodyPoseBiomechanics(target, style: style, onSubProgress: onSubProgress)
            let s = res.summary
            var details: [String] = [
                String(localized: "\(s.jointCount) joints · \(s.symmetryScore)% symmetry")
            ]
            if let lk = s.leftKneeDeg { details.append("L-Knee \(lk)°") }
            if let rk = s.rightKneeDeg { details.append("R-Knee \(rk)°") }
            if let le = s.leftElbowDeg { details.append("L-Elbow \(le)°") }
            if let re = s.rightElbowDeg { details.append("R-Elbow \(re)°") }
            if let lean = s.torsoLeanDeg { details.append("Torso lean \(lean)°") }
            return StudioExecutionResult(
                summary: String(localized: "Rendered Vision AI biomechanical pose HUD (\(details.joined(separator: " · ")))."),
                actionLabel: String(localized: "Body Pose HUD"),
                systemImage: "figure.walk.motion",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createSyncedLyricVideo(aspect):
            let res = try await StudioPrismAppleEngines.createSyncedLyricVideo(files, aspect: aspect, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Rendered Liquid Glass synced lyric video with \(res.lineCount) timed verses (\(Int(res.durationSeconds.rounded()))s, .mp4)."),
                actionLabel: String(localized: "Synced Lyric Video"),
                systemImage: "quote.bubble.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .convertToLRCLyrics:
            guard let target = files.first else { throw StudioPrismEngineError.unsupportedInput }
            let res = try await StudioPrismAppleEngines.convertToLRCLyrics(target, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Exported \(res.lineCount) timestamped lyric lines to standard .lrc format."),
                actionLabel: String(localized: "Synced LRC Lyrics"),
                systemImage: "music.note.list",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .masterOrStyleAudio(preset, targetLUFS):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.masterOrStyleAudio(target, preset: preset, targetLUFS: targetLUFS, onSubProgress: onSubProgress)
            let m = res.metrics
            return StudioExecutionResult(
                summary: String(localized: "Processed '\(m.presetName)': \(String(format: "%.1f", m.inputLUFS)) → \(String(format: "%.1f", m.outputLUFS)) LUFS (peak \(String(format: "%.1f", m.truePeakDB)) dBTP)."),
                actionLabel: m.presetName,
                systemImage: "dial.high.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .exportSQLiteStudioReport(format, tableFilter):
            guard let target = files.first(where: {
                let e = URL(filePath: $0.filename).pathExtension.lowercased()
                return e == "sqlite" || e == "sqlite3" || e == "db"
            }) ?? files.first else { throw StudioPrismEngineError.unsupportedInput }
            let res = try await StudioPrismAppleEngines.exportSQLiteStudioReport(target, outputFormat: format, tableNameFilter: tableFilter, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Exported SQLite snapshot (\(res.tableCount) tables, \(res.totalRows) rows) as .\(format.lowercased())."),
                actionLabel: String(localized: "SQLite Explorer"),
                systemImage: "cylinder.split.1x2.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .extractColorSwatchASE(swatchCount):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioPrismEngineError.unsupportedInput
            }
            let res = try await StudioPrismAppleEngines.extractColorSwatchASE(target, swatchCount: swatchCount, onSubProgress: onSubProgress)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.swatches.count)-color Adobe Swatch palette '\(res.paletteTitle)' (.ase)."),
                actionLabel: String(localized: "Adobe Swatch Palette"),
                systemImage: "swatchpalette.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .developCameraRAW(preset, exposureEV, outputFormat):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioAuroraEngineError.unsupportedInput
            }
            let res = try await StudioAuroraAppleEngines.developCameraRAW(
                target,
                preset: preset,
                exposureEV: exposureEV,
                outputFormat: outputFormat,
                onSubProgress: onSubProgress
            )
            let evNote = abs(res.appliedEV) > 0.01
                ? String(format: " (%@%.1f EV)", res.appliedEV > 0 ? "+" : "", res.appliedEV)
                : ""
            return StudioExecutionResult(
                summary: String(localized: "Developed \(res.cameraModel) RAW with \(res.presetLabel)\(evNote) · \(res.dimensions) Display P3."),
                actionLabel: String(localized: "Camera RAW Lab"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createWalletPassPKPass(styleHint, titleHint, promptContext):
            let res = try await StudioAuroraAppleEngines.createWalletPassPKPass(
                files,
                styleHint: styleHint,
                titleHint: titleHint,
                promptContext: promptContext,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Apple Wallet Pass"),
                systemImage: "wallet.pass.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateMusicXMLScore(titleHint, transposeSemitones):
            let res = try await StudioAuroraAppleEngines.generateMusicXMLScore(
                files,
                titleHint: titleHint,
                transposeSemitones: transposeSemitones,
                onSubProgress: onSubProgress
            )
            let noteCount = res.score.notes.filter { !$0.isRest }.count
            return StudioExecutionResult(
                summary: String(localized: "Engraved '\(res.score.title)' (\(res.score.measureCount) measures, \(noteCount) notes, \(res.score.keyName), \(res.score.tempoBPM) BPM) as MusicXML 4.0."),
                actionLabel: String(localized: "MusicXML Sheet Score"),
                systemImage: "music.quarternote.3",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateAnkiFlashcardDeck(deckTitle, cardCount, promptTopic):
            let res = try await StudioAuroraAppleEngines.generateAnkiFlashcardDeck(
                files,
                deckTitle: deckTitle,
                cardCount: cardCount,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: String(localized: "Compiled '\(res.deck.deckName)' with \(res.deck.cards.count) spaced-repetition flashcards (.apkg)."),
                actionLabel: String(localized: "Anki Flashcard Deck"),
                systemImage: "rectangle.stack.fill.badge.plus",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createComputationalLongExposure(mode, frameCount, stabilize):
            let res = try await StudioAuroraAppleEngines.createComputationalLongExposure(
                files,
                mode: mode,
                frameCount: frameCount,
                stabilize: stabilize,
                onSubProgress: onSubProgress
            )
            let spanStr = String(format: "%.1fs", res.simulatedSpanSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Blended \(res.usedFrames) Vision-aligned frames (\(spanStr)) into \(res.modeLabel)."),
                actionLabel: res.modeLabel,
                systemImage: "camera.shutter.button.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateUnifiedDiffPatch(contextLines):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let pair = textFiles.count >= 2 ? textFiles : files
            guard pair.count >= 2 else { throw StudioAuroraEngineError.diffRequiresTwoFiles }
            let res = try StudioAuroraAppleEngines.generateUnifiedDiffPatch(pair[0], pair[1], contextLines: contextLines)
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Unified Diff Patch"),
                systemImage: "arrow.left.arrow.right.square.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .convertOrAuditPlistOrCatalog(targetFormat):
            guard let target = files.first(where: {
                let e = URL(filePath: $0.filename).pathExtension.lowercased()
                return e == "plist" || e == "xcstrings" || e == "json"
            }) ?? files.first else {
                throw StudioAuroraEngineError.unsupportedInput
            }
            let res = try await StudioAuroraAppleEngines.convertOrAuditPlistOrCatalog(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            let isCat = URL(filePath: target.filename).pathExtension.lowercased() == "xcstrings"
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: isCat ? String(localized: "Localization Audit") : String(localized: "Property List Studio"),
                systemImage: isCat ? "globe.badge.chevron.backward" : "list.bullet.rectangle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertExcelXLSX(targetFormat, titleHint, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrConvertExcelXLSX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Excel Workbook Studio"),
                systemImage: "tablecells.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertWordDOCX(targetFormat, titleHint, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrConvertWordDOCX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Word Document Studio"),
                systemImage: "doc.text.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .encryptOrDecryptVault(mode, passphrase, hint):
            let res = try await StudioNebulaAppleEngines.encryptOrDecryptVault(
                files,
                mode: mode,
                passphrase: passphrase,
                hint: hint,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: res.isEncrypted ? String(localized: "AES-256 Studio Vault") : String(localized: "Vault Unlocked"),
                systemImage: res.isEncrypted ? "lock.shield.fill" : "lock.open.fill",
                textOutput: res.detailText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .applyOrInspectInvisibleImageSeal(mode, message, author):
            guard let target = files.first(where: { isImageFile($0) }) ?? files.first else {
                throw StudioNebulaEngineError.unsupportedInput
            }
            let res = try StudioNebulaAppleEngines.applyOrInspectInvisibleImageSeal(
                target,
                mode: mode,
                message: message,
                author: author,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Invisible Provenance Seal"),
                systemImage: "checkmark.seal.fill",
                textOutput: res.output == nil ? res.summaryText : nil,
                outputFiles: res.output.map { [$0] } ?? [],
                completedAt: .now
            )

        case let .inspectOrConvertCertificate(targetFormat):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try StudioNebulaAppleEngines.inspectOrConvertCertificate(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "X.509 Certificate Lab"),
                systemImage: "checkerboard.shield",
                textOutput: res.detailMarkdown,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .processOrCreateJupyterNotebook(targetFormat, promptTopic):
            let res = try await StudioNebulaAppleEngines.processOrCreateJupyterNotebook(
                files,
                targetFormat: targetFormat,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Jupyter Notebook Lab"),
                systemImage: "book.pages.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .processEmailEML(mode):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try await StudioNebulaAppleEngines.processEmailEML(
                target,
                mode: mode,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Email Archive Studio"),
                systemImage: "envelope.open.fill",
                textOutput: res.textOutput,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .analyzeAudioSpectrogram(colorMap, scale):
            guard let target = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioNebulaEngineError.unsupportedInput
            }
            let res = try await StudioNebulaAppleEngines.analyzeAudioSpectrogram(
                target,
                colorMap: colorMap,
                scale: scale,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Forensic Spectrogram"),
                systemImage: "waveform.path.ecg.rectangle.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectComicCBZ(titleHint, isMangaRTL):
            let res = try await StudioNebulaAppleEngines.createOrInspectComicCBZ(
                files,
                titleHint: titleHint,
                isMangaRTL: isMangaRTL,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Comic Archive Studio"),
                systemImage: "books.vertical.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrInspectMermaidDiagram(diagramType, promptTopic):
            let res = try await StudioNebulaAppleEngines.createOrInspectMermaidDiagram(
                files,
                diagramType: diagramType,
                promptTopic: promptTopic,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Mermaid Diagram Studio"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .convertStructuredConfig(targetFormat):
            guard let target = files.first else { throw StudioNebulaEngineError.unsupportedInput }
            let res = try StudioNebulaAppleEngines.convertStructuredConfig(
                target,
                targetFormat: targetFormat,
                onSubProgress: onSubProgress
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Config Transcoder"),
                systemImage: "curlybraces.square.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertPresentationPPTX(targetFormat, theme, slideCount, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.createOrConvertPresentationPPTX(
                files,
                targetFormat: targetFormat,
                theme: theme,
                slideCount: slideCount,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "PowerPoint Studio"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrConvertChordPro(targetFormat, transposeSemitones, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.generateOrConvertChordPro(
                files,
                targetFormat: targetFormat,
                transposeSemitones: transposeSemitones,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "ChordPro Lead Sheet"),
                systemImage: "guitars.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createOrConvertMindMapOPML(targetFormat, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.createOrConvertMindMapOPML(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "OPML Mind Map"),
                systemImage: "circle.hexagongrid.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .extractOrConvertBibliography(targetFormat, citationStyle, promptTopic):
            let res = try await StudioCelestiaAppleEngines.extractOrConvertBibliography(
                files,
                targetFormat: targetFormat,
                citationStyle: citationStyle,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "Citation Studio"),
                systemImage: "text.book.closed.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .auditOrSanitizeHARTrace(mode):
            guard let target = files.first else { throw StudioCelestiaEngineError.harParseFailed }
            let res = try await StudioCelestiaAppleEngines.auditOrSanitizeHARTrace(target, mode: mode)
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "HAR Network Lab"),
                systemImage: "network",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .inspectOrConvertICCProfile(mode, targetProfileName):
            let res = try StudioCelestiaAppleEngines.inspectOrConvertICCProfile(
                files,
                mode: mode,
                targetProfileName: targetProfileName
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "ICC Gamut Lab"),
                systemImage: "scope",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .generateOrConvertLaTeX(targetFormat, titleHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.generateOrConvertLaTeX(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "LaTeX Paper Studio"),
                systemImage: "function",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .buildOrParseRSSFeed(targetFormat, titleHint, authorHint, promptTopic):
            let res = try await StudioCelestiaAppleEngines.buildOrParseRSSFeed(
                files,
                targetFormat: targetFormat,
                titleHint: titleHint,
                authorHint: authorHint,
                promptTopic: promptTopic
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "RSS Feed Studio"),
                systemImage: "dot.radiowaves.up.forward",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .sculptImageTo3DSTL(mode, widthMM, maxDepthMM, isolateSubject):
            guard let target = files.first else { throw StudioCelestiaEngineError.stlSculptFailed }
            let res = try await StudioCelestiaAppleEngines.sculptImageTo3DSTL(
                target,
                mode: mode,
                widthMM: widthMM,
                maxDepthMM: maxDepthMM,
                isolateSubject: isolateSubject
            )
            return StudioExecutionResult(
                summary: res.summaryText,
                actionLabel: String(localized: "3D STL Sculptor"),
                systemImage: "cube.transparent.fill",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .smartAutoRenameFiles:
            let renamed = try await StudioAdvancedEngines.smartAutoRenameFiles(files)
            return StudioExecutionResult(
                summary: String(localized: "Smart-renamed \(renamed.count) file(s) using capture date and on-device Vision AI content."),
                actionLabel: String(localized: "Smart Auto-Rename"),
                systemImage: "text.badge.star",
                textOutput: nil,
                outputFiles: renamed,
                completedAt: .now
            )

        case let .extractAnimatedImageFrames(maxFrames):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractAnimatedImageFrames(imageFile, maxFrames: maxFrames)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.outputs.count) PNG frame(s) from \(imageFile.filename) (\(res.totalFrames) total frames)."),
                actionLabel: String(localized: "Animated Frames"),
                systemImage: "photo.stack.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .redactSensitiveDocument:
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? files : textFiles
            let res = try await StudioAdvancedEngines.redactSensitiveTextInDocuments(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Redacted \(res.totalRedactions) sensitive item(s) across \(res.outputs.count) document(s)."),
                actionLabel: String(localized: "Document Privacy Redact"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .analyzeDocumentTextMetrics:
            let report = try await StudioAdvancedEngines.analyzeDocumentTextMetrics(files)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed word count, reading time, named entities, and keywords with Apple NaturalLanguage."),
                actionLabel: String(localized: "Document Analytics"),
                systemImage: "text.magnifyingglass",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .stampPhotoDateOverlay(customDateText):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let stamped = try await StudioAdvancedEngines.stampPhotoDateOverlay(targetFiles, customDateText: customDateText)
            return StudioExecutionResult(
                summary: String(localized: "Stamped retro 35mm film date on \(stamped.count) photo(s)."),
                actionLabel: String(localized: "Film Date Stamp"),
                systemImage: "calendar.badge.clock",
                textOutput: nil,
                outputFiles: stamped,
                completedAt: .now
            )

        case .analyzeDocumentSentiment:
            let report = try await StudioAdvancedEngines.analyzeDocumentSentiment(files)
            return StudioExecutionResult(
                summary: String(localized: "Analyzed overall tone and paragraph sentiment with Apple NaturalLanguage."),
                actionLabel: String(localized: "Sentiment & Tone"),
                systemImage: "face.smiling",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .addPDFPageNumbers:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.addPDFPageNumbers(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Stamped page numbers across \(saved.count) PDF documents.")
                    : String(localized: "Stamped page numbers across every page of \(targetFiles[0].filename)."),
                actionLabel: String(localized: "PDF Page Numbers"),
                systemImage: "list.number",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .generateDataChart(title, labels, values, horizontal):
            let saved = try StudioAdvancedEngines.generateDataChartPNG(
                title: title,
                labels: labels,
                values: values,
                horizontal: horizontal
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution bar chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Data Chart"),
                systemImage: "chart.bar.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createCircularAvatar(size):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createCircularAvatar(targetFiles, size: size)
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) circular transparent avatar PNG(s)."),
                actionLabel: String(localized: "Circular Avatar"),
                systemImage: "person.crop.circle.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .convertStructuredData(targetFormat):
            let dataFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let saved = try StudioAdvancedEngines.convertStructuredData(dataFile, targetFormat: targetFormat)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(dataFile.filename) cleanly to \(targetFormat.uppercased())."),
                actionLabel: String(localized: "Data Convert"),
                systemImage: "tablecells",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .analyzeStructuredData(groupByColumn, valueColumn):
            let dataFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let report = try StudioAdvancedEngines.analyzeStructuredData(
                dataFile,
                groupByColumn: groupByColumn,
                valueColumn: valueColumn
            )
            return StudioExecutionResult(
                summary: String(localized: "Computed exact statistics for \(dataFile.filename)."),
                actionLabel: String(localized: "Data Analysis"),
                systemImage: "chart.bar.doc.horizontal",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .replaceTextInDocument(find, replaceWith, caseSensitive):
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? [files[0]] : textFiles
            var saved: [StudioOutputFile] = []
            var totalReplaced = 0
            for (index, textFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try StudioAdvancedEngines.replaceTextInDocument(
                    textFile,
                    find: find,
                    replaceWith: replaceWith,
                    caseSensitive: caseSensitive
                )
                saved.append(res.output)
                totalReplaced += res.replacementCount
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: String(localized: "Replaced \(totalReplaced) occurrence(s) across \(saved.count) file(s)."),
                actionLabel: String(localized: "Find & Replace"),
                systemImage: "magnifyingglass",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .shiftSubtitleTiming(offsetSeconds):
            let subFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let res = try StudioAdvancedEngines.shiftSubtitleTimestamps(subFile, offsetSeconds: offsetSeconds)
            let sign = offsetSeconds >= 0 ? "+" : ""
            return StudioExecutionResult(
                summary: String(localized: "Shifted \(res.shiftedCueCount) subtitle cue(s) by \(sign)\(String(format: "%.2fs", offsetSeconds))."),
                actionLabel: String(localized: "Sync Subtitles"),
                systemImage: "captions.bubble",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createPolaroidFrame(caption):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createPolaroidFrame(targetFiles, caption: caption)
            return StudioExecutionResult(
                summary: String(localized: "Framed \(saved.count) photo(s) as Polaroid print card(s)."),
                actionLabel: String(localized: "Polaroid Frame"),
                systemImage: "photo.artframe",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .convertImageToBase64DataURI:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let uri = try StudioAdvancedEngines.convertImageToBase64DataURI(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Encoded \(imageFile.filename) as a Base64 Data URI (\(uri.count) chars)."),
                actionLabel: String(localized: "Base64 Data URI"),
                systemImage: "chevron.left.forwardslash.chevron.right",
                textOutput: uri,
                outputFiles: [],
                completedAt: .now
            )

        case let .changeAudioSpeed(speedMultiplier):
            let audioFiles = files.filter { isAudioFile($0) || isVideoFile($0) }
            let targetFiles = audioFiles.isEmpty ? [files[0]] : audioFiles
            var saved: [StudioOutputFile] = []
            var applied = speedMultiplier
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.changeAudioSpeed(audioFile, speedMultiplier: speedMultiplier)
                saved.append(res.output)
                applied = res.appliedSpeed
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Adjusted playback speed to \(String(format: "%.2gx", applied)) for \(saved.count) audio files.")
                    : String(localized: "Adjusted audio playback speed to \(String(format: "%.2gx", applied))."),
                actionLabel: String(localized: "Audio Speed"),
                systemImage: "gauge.with.dots.needle.67percent",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyImageRoundedCorners(cornerRadiusPercent):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageRoundedCorners(
                targetFiles,
                cornerRadiusPercent: cornerRadiusPercent
            )
            return StudioExecutionResult(
                summary: String(localized: "Rounded corners on \(saved.count) image(s) as transparent PNG."),
                actionLabel: String(localized: "Rounded Corners"),
                systemImage: "square.on.square.dashed",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .applyVideoFilter(style):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.applyVideoFilter(videoFile, style: style))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Applied \(style.displayLabel) GPU video filter to \(saved.count) videos.")
                    : String(localized: "Applied \(style.displayLabel) GPU video filter to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video \(style.displayLabel)"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createAnimatedGIFFromImages(frameDelaySeconds):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.createAnimatedGIFFromImages(
                targetFiles,
                frameDelaySeconds: frameDelaySeconds
            )
            return StudioExecutionResult(
                summary: String(localized: "Created an animated GIF from \(targetFiles.count) image(s)."),
                actionLabel: String(localized: "Images to GIF"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createSplitScreenVideo:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let saved = try await StudioAdvancedEngines.createSplitScreenVideo(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p side-by-side split-screen comparison video."),
                actionLabel: String(localized: "Split-Screen Video"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createPictureInPictureVideo(corner):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.count >= 2 ? videoFiles : files
            let saved = try await StudioAdvancedEngines.createPictureInPictureVideo(targetFiles, corner: corner)
            return StudioExecutionResult(
                summary: String(localized: "Created a 1080p Picture-in-Picture video with overlay in \(corner)."),
                actionLabel: String(localized: "Picture-in-Picture"),
                systemImage: "pip.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .renderAudioWaveformPNG(title):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.renderAudioWaveformPNG(audioFile, title: title)
            return StudioExecutionResult(
                summary: String(localized: "Rendered a high-resolution audio waveform PNG from \(audioFile.filename)."),
                actionLabel: String(localized: "Waveform PNG"),
                systemImage: "waveform",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .extractZIPArchive:
            let zipFile = files.first(where: { $0.filename.lowercased().hasSuffix(".zip") }) ?? files[0]
            let saved = try await StudioAdvancedEngines.extractZIPArchive(zipFile)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) file(s) from \(zipFile.filename)."),
                actionLabel: String(localized: "Extract ZIP"),
                systemImage: "doc.zipper",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .addVideoFadeInOut(fadeInSeconds, fadeOutSeconds):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.addVideoFadeInOut(
                    videoFile,
                    fadeInSeconds: fadeInSeconds,
                    fadeOutSeconds: fadeOutSeconds
                ))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Added smooth fade-in/out to \(saved.count) videos.")
                    : String(localized: "Added smooth fade-in (\(String(format: "%.1fs", fadeInSeconds))) and fade-out (\(String(format: "%.1fs", fadeOutSeconds))) to \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Video Fade"),
                systemImage: "circle.lefthalf.filled",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createIntroTitleVideo(title, subtitle, aspectRatio, theme, durationSeconds):
            let audioFile = files.first(where: { isAudioFile($0) })
            let saved = try await StudioAdvancedEngines.createIntroTitleVideo(
                title: title,
                subtitle: subtitle,
                aspectRatio: aspectRatio,
                theme: theme,
                durationSeconds: durationSeconds,
                audioFile: audioFile
            )
            return StudioExecutionResult(
                summary: String(localized: "Created a \(String(format: "%.1fs", durationSeconds)) \(aspectRatio) intro title video (\(saved.filename))."),
                actionLabel: String(localized: "Intro Title Video"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .mergeTextDocuments:
            let textFiles = files.filter { isTextDocumentFile($0) }
            let targetFiles = textFiles.isEmpty ? files : textFiles
            let res = try StudioAdvancedEngines.mergeTextDocuments(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) text document(s) into \(res.output.filename)."),
                actionLabel: String(localized: "Merge Text Docs"),
                systemImage: "doc.on.doc",
                textOutput: res.combinedText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .splitImageIntoGrid(columns, rows):
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createImageGridSplit(imageFile, columns: columns, rows: rows)
            return StudioExecutionResult(
                summary: String(localized: "Split \(imageFile.filename) into \(saved.count) PNG grid tile(s) (\(columns)×\(rows))."),
                actionLabel: String(localized: "Grid Split"),
                systemImage: "square.grid.3x3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .stripSubtitleTimestamps:
            let subFile = files.first(where: { isTextDocumentFile($0) }) ?? files[0]
            let res = try StudioAdvancedEngines.stripSubtitleTimestamps(subFile)
            return StudioExecutionResult(
                summary: String(localized: "Stripped timestamps from \(subFile.filename) and saved clean script (\(res.output.filename))."),
                actionLabel: String(localized: "Clean Script"),
                systemImage: "text.alignleft",
                textOutput: res.cleanText,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .scanDocumentPerspective(enhanceContrast):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.scanAndDeskewDocuments(targetFiles, enhanceContrast: enhanceContrast)
            let desc = res.detectedCount > 0
                ? String(localized: "Deskewed and scanned \(res.detectedCount) document(s) using Vision.")
                : String(localized: "Enhanced \(res.outputs.count) image(s) for crisp document readability.")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Document Scan"),
                systemImage: "doc.viewfinder.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .stitchImagesHorizontally(format):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.count >= 2 ? imageFiles : files
            let saved = try await StudioAdvancedEngines.stitchImagesHorizontally(targetFiles, format: format)
            return StudioExecutionResult(
                summary: String(localized: "Stitched \(targetFiles.count) image(s) horizontally into one \(format.rawValue.uppercased())."),
                actionLabel: String(localized: "Horizontal Stitch"),
                systemImage: "rectangle.split.2x1.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .generateBarcode(content, symbology):
            let saved = try StudioAdvancedEngines.generateBarcodePNG(content: content, symbology: symbology)
            return StudioExecutionResult(
                summary: String(localized: "Generated a high-resolution \(symbology.uppercased()) barcode PNG."),
                actionLabel: String(localized: "Barcode"),
                systemImage: "barcode",
                textOutput: content,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .cropVideoToAspectRatio(aspectRatio):
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.cropVideoToAspectRatio(videoFile, aspectRatio: aspectRatio))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Center-cropped \(saved.count) videos to fill \(aspectRatio) with zero borders.")
                    : String(localized: "Center-cropped \(targetFiles[0].filename) to fill \(aspectRatio) with zero borders."),
                actionLabel: String(localized: "Crop Video"),
                systemImage: "crop",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .normalizeAudioLoudness:
            let audioFiles = files.filter { isAudioFile($0) || isVideoFile($0) }
            let targetFiles = audioFiles.isEmpty ? [files[0]] : audioFiles
            var saved: [StudioOutputFile] = []
            var lastGainDB: Double = 0
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.normalizeAudioLoudness(audioFile)
                saved.append(res.output)
                lastGainDB = res.appliedGainDB
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            let sign = lastGainDB >= 0 ? "+" : ""
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Normalized audio loudness for \(saved.count) files.")
                    : String(localized: "Normalized audio loudness for \(targetFiles[0].filename) (\(sign)\(String(format: "%.1f", lastGainDB)) dB)."),
                actionLabel: String(localized: "Normalize Audio"),
                systemImage: "waveform.badge.plus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .redactSensitiveText(keywords):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.redactSensitiveTextInImages(targetFiles, keywords: keywords)
            let desc = res.redactedCount == 0
                ? String(localized: "No matching sensitive text was detected in the image(s).")
                : String(localized: "Redacted \(res.redactedCount) sensitive text region(s) across \(res.outputs.count) image(s).")
            return StudioExecutionResult(
                summary: desc,
                actionLabel: String(localized: "Redact Text"),
                systemImage: "eye.slash.fill",
                textOutput: nil,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .flipVideoHorizontally:
            let videoFiles = files.filter { isVideoFile($0) }
            let targetFiles = videoFiles.isEmpty ? [files[0]] : videoFiles
            var saved: [StudioOutputFile] = []
            for (index, videoFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.flipVideoHorizontally(videoFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Flipped \(saved.count) videos horizontally on GPU.")
                    : String(localized: "Flipped \(targetFiles[0].filename) horizontally on GPU."),
                actionLabel: String(localized: "Flip Video"),
                systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .trimAudioSilence:
            let audioFiles = files.filter { isAudioFile($0) || isVideoFile($0) }
            let targetFiles = audioFiles.isEmpty ? [files[0]] : audioFiles
            var saved: [StudioOutputFile] = []
            var lastRange: (Double, Double) = (0, 0)
            for (index, audioFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                let res = try await StudioAdvancedEngines.trimAudioSilence(audioFile)
                saved.append(res.output)
                lastRange = (res.trimmedStart, res.trimmedEnd)
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Trimmed leading/trailing silence from \(saved.count) audio files.")
                    : String(localized: "Trimmed leading/trailing silence (kept \(String(format: "%.1fs", lastRange.0))–\(String(format: "%.1fs", lastRange.1)))."),
                actionLabel: String(localized: "Trim Silence"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .adjustImageColor(brightness, contrast, saturation):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.adjustImageColor(
                targetFiles,
                brightness: brightness,
                contrast: contrast,
                saturation: saturation
            )
            return StudioExecutionResult(
                summary: String(localized: "Adjusted brightness, contrast, and saturation on \(saved.count) image(s)."),
                actionLabel: String(localized: "Color Grade"),
                systemImage: "slider.horizontal.3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .createBoomerangVideo:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createBoomerangVideo(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a smooth forward-and-reverse Boomerang MP4 from \(videoFile.filename)."),
                actionLabel: String(localized: "Boomerang"),
                systemImage: "repeat.circle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createDieCutStickers(borderWidth):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createDieCutStickers(targetFiles, borderWidth: borderWidth)
            return StudioExecutionResult(
                summary: String(localized: "Created \(saved.count) white-bordered die-cut sticker PNG(s)."),
                actionLabel: String(localized: "Die-Cut Sticker"),
                systemImage: "star.square.on.square.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .crossfadeAudioClips(crossfadeSeconds):
            let audioFiles = files.filter { isAudioFile($0) }
            let targetFiles = audioFiles.count >= 2 ? audioFiles : files
            let saved = try await StudioAdvancedEngines.createAudioCrossfadeMix(targetFiles, crossfadeSeconds: crossfadeSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Merged \(targetFiles.count) audio tracks with a \(String(format: "%.1fs", crossfadeSeconds)) crossfade."),
                actionLabel: String(localized: "Crossfade Audio"),
                systemImage: "waveform.path",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createDarkModePDF:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.createDarkModePDF(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Converted \(saved.count) PDF documents into Dark Mode PDFs.")
                    : String(localized: "Converted \(targetFiles[0].filename) into an eye-friendly Dark Mode PDF."),
                actionLabel: String(localized: "Dark Mode PDF"),
                systemImage: "moon.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .watermarkImagesTiled(text):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.watermarkImagesTiled(targetFiles, text: text)
            return StudioExecutionResult(
                summary: String(localized: "Applied diagonal repeating proof watermark to \(saved.count) image(s)."),
                actionLabel: String(localized: "Tiled Watermark"),
                systemImage: "textformat",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createCalendarICS(title, startISO, endISO, location, notes):
            let saved = try StudioAdvancedEngines.createCalendarICS(
                title: title,
                startISO: startISO,
                endISO: endISO,
                location: location,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Created Apple Calendar event file (\(saved.filename))."),
                actionLabel: String(localized: "Calendar Event"),
                systemImage: "calendar.badge.plus",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createContactVCard(fullName, organization, title, phone, email, website, notes):
            let saved = try StudioAdvancedEngines.createContactVCard(
                fullName: fullName,
                organization: organization,
                title: title,
                phone: phone,
                email: email,
                website: website,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Created Apple Contacts vCard (\(saved.filename))."),
                actionLabel: String(localized: "Contact Card"),
                systemImage: "person.crop.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createPDFTwoUpHandout:
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createPDFTwoUpHandout(pdfFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a 2-up landscape handout PDF from \(pdfFile.filename)."),
                actionLabel: String(localized: "2-Up Handout PDF"),
                systemImage: "rectangle.split.2x1",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createTitleThumbnail(title, subtitle):
            let targetFile = files.first(where: { isVideoFile($0) || isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createTitleThumbnail(targetFile, title: title, subtitle: subtitle)
            return StudioExecutionResult(
                summary: String(localized: "Designed a cover thumbnail PNG with title overlay (\(saved.filename))."),
                actionLabel: String(localized: "Cover Thumbnail"),
                systemImage: "photo.artframe",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createWiFiQRCodeCard(ssid, password, security):
            let saved = try StudioAdvancedEngines.createWiFiQRCodeCard(ssid: ssid, password: password, security: security)
            return StudioExecutionResult(
                summary: String(localized: "Created a printable Wi-Fi auto-join QR card for \(ssid)."),
                actionLabel: String(localized: "Wi-Fi QR Card"),
                systemImage: "wifi",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createImageBorderFrame(borderPercent, colorHex):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createImageBorderFrame(
                targetFiles,
                borderPercent: borderPercent,
                colorHex: colorHex
            )
            return StudioExecutionResult(
                summary: String(localized: "Added a clean \(colorHex) gallery border frame to \(saved.count) image(s)."),
                actionLabel: String(localized: "Border Frame"),
                systemImage: "square.dashed",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .overlayLogoOnVideo(corner):
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let logoFile = files.first(where: { isImageFile($0) }) else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let saved = try await StudioAdvancedEngines.overlayLogoOnVideo(
                videoFile: videoFile,
                logoFile: logoFile,
                corner: corner
            )
            return StudioExecutionResult(
                summary: String(localized: "Overlaid \(logoFile.filename) onto \(videoFile.filename) in \(corner)."),
                actionLabel: String(localized: "Logo Overlay"),
                systemImage: "photo.badge.plus",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createPassportIDPhotoSheet:
            let imageFile = files.first(where: { isImageFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.createPassportIDPhotoSheet(imageFile)
            return StudioExecutionResult(
                summary: String(localized: "Created a printable 4×6-inch 6-up ID/passport photo sheet from \(imageFile.filename)."),
                actionLabel: String(localized: "ID Photo Sheet"),
                systemImage: "person.crop.rectangle.stack.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .stripPDFMetadata:
            let pdfFiles = files.filter { isPDFFile($0) }
            let targetFiles = pdfFiles.isEmpty ? [files[0]] : pdfFiles
            var saved: [StudioOutputFile] = []
            for (index, pdfFile) in targetFiles.enumerated() {
                try Task.checkCancellation()
                saved.append(try await StudioAdvancedEngines.stripPDFMetadata(pdfFile))
                onSubProgress?(Double(index + 1) / Double(max(1, targetFiles.count)))
            }
            return StudioExecutionResult(
                summary: targetFiles.count > 1
                    ? String(localized: "Removed hidden metadata from \(saved.count) PDF documents.")
                    : String(localized: "Removed author, creator, and hidden metadata from \(targetFiles[0].filename)."),
                actionLabel: String(localized: "Scrub PDF Metadata"),
                systemImage: "hand.raised.shield.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createPresentationSlidesPDF(deckTitle, subtitle, slideTitles, slideBullets, theme):
            let saved = try StudioAdvancedEngines.createPresentationSlidesPDF(
                deckTitle: deckTitle,
                subtitle: subtitle,
                slideTitles: slideTitles,
                slideBullets: slideBullets,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated a \(slideTitles.count + 1)-slide 16:9 presentation deck PDF (\(saved.filename))."),
                actionLabel: String(localized: "Slide Deck PDF"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .extractSignaturePNG:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createSignatureTransparentPNG(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(saved.count) transparent handwritten signature PNG(s)."),
                actionLabel: String(localized: "Signature PNG"),
                systemImage: "signature",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .generatePieChart(title, labels, values):
            let saved = try StudioAdvancedEngines.generatePieChartPNG(title: title, labels: labels, values: values)
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution donut/pie chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Pie Chart"),
                systemImage: "chart.pie.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .inspectZIPContents:
            let zipFile = files.first(where: { $0.filename.lowercased().hasSuffix(".zip") }) ?? files[0]
            let report = try StudioAdvancedEngines.inspectZIPContents(zipFile)
            return StudioExecutionResult(
                summary: String(localized: "Inspected contents of \(zipFile.filename) without extracting."),
                actionLabel: String(localized: "Inspect ZIP"),
                systemImage: "doc.zipper",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .signPDFWithImage(pageNumber, corner):
            guard let pdfFile = files.first(where: { isPDFFile($0) }),
                  let sigFile = files.first(where: { isImageFile($0) }) else {
                throw StudioAdvancedEngineError.invalidPDF
            }
            let saved = try await StudioAdvancedEngines.stampSignatureOnPDF(
                pdfFile: pdfFile,
                signatureFile: sigFile,
                pageNumber: pageNumber,
                corner: corner
            )
            return StudioExecutionResult(
                summary: String(localized: "Stamped signature onto \(pdfFile.filename) (\(saved.filename))."),
                actionLabel: String(localized: "Sign PDF"),
                systemImage: "signature",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .generateLineChart(title, labels, values):
            let saved = try StudioAdvancedEngines.generateLineChartPNG(title: title, labels: labels, values: values)
            return StudioExecutionResult(
                summary: String(localized: "Generated high-resolution trend line chart PNG (\(saved.filename))."),
                actionLabel: String(localized: "Line Chart"),
                systemImage: "chart.xyaxis.line",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .addPDFHeaderFooter(headerText, footerText):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.addPDFHeaderFooter(
                pdfFile,
                headerText: headerText,
                footerText: footerText
            )
            return StudioExecutionResult(
                summary: String(localized: "Added custom header/footer across every page of \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Header & Footer"),
                systemImage: "doc.text.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .burnSubtitlesOnVideo:
            guard let videoFile = files.first(where: { isVideoFile($0) }),
                  let subFile = files.first(where: { isTextDocumentFile($0) }) else {
                throw StudioAdvancedEngineError.noVideoTrackFound
            }
            let saved = try await StudioAdvancedEngines.burnSubtitlesOnVideo(
                videoFile: videoFile,
                subtitleFile: subFile
            )
            return StudioExecutionResult(
                summary: String(localized: "Burned synchronized subtitles from \(subFile.filename) onto \(videoFile.filename) on GPU."),
                actionLabel: String(localized: "Burn Subtitles"),
                systemImage: "captions.bubble.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createInvoicePDF(title, issuer, client, itemNames, itemAmounts, currency, notes):
            let saved = try StudioAdvancedEngines.createInvoicePDF(
                invoiceTitle: title,
                issuer: issuer,
                client: client,
                itemNames: itemNames,
                itemAmounts: itemAmounts,
                currency: currency,
                notes: notes
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated clean vector invoice/quote PDF (\(saved.filename))."),
                actionLabel: String(localized: "Invoice PDF"),
                systemImage: "doc.plaintext.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .compareTextDocuments:
            let textFiles = files.filter { isTextDocumentFile($0) }
            let pair = textFiles.count >= 2 ? textFiles : files
            guard pair.count >= 2 else {
                throw StudioAdvancedEngineError.exportFailed
            }
            let diffRes = try? StudioAuroraAppleEngines.generateUnifiedDiffPatch(pair[0], pair[1], contextLines: 3)
            let report = try StudioAdvancedEngines.compareTextDocuments(pair[0], pair[1])
            return StudioExecutionResult(
                summary: diffRes?.summaryText ?? String(localized: "Compared \(pair[0].filename) and \(pair[1].filename) line-by-line."),
                actionLabel: String(localized: "Text Diff"),
                systemImage: "arrow.left.arrow.right.square",
                textOutput: diffRes == nil ? report : nil,
                outputFiles: diffRes.map { [$0.output] } ?? [],
                completedAt: .now
            )

        case .reverseVideo:
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.reverseVideo(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Reversed video playback for \(videoFile.filename)."),
                actionLabel: String(localized: "Reverse Video"),
                systemImage: "backward.frame.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .createColoringPageLineArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.createColoringPageLineArt(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into sketch / coloring-page line art PNG."),
                actionLabel: String(localized: "Line Art Sketch"),
                systemImage: "pencil.and.outline",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createChecklistPDF(title, items, subtitle):
            let saved = try StudioAdvancedEngines.createChecklistPDF(title: title, items: items, subtitle: subtitle)
            return StudioExecutionResult(
                summary: String(localized: "Created printable vector checklist PDF with \(items.count) items (\(saved.filename))."),
                actionLabel: String(localized: "Checklist PDF"),
                systemImage: "checklist",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .loopAudio(repeatCount):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.loopAudio(audioFile, repeatCount: repeatCount)
            return StudioExecutionResult(
                summary: String(localized: "Looped \(audioFile.filename) \(max(2, min(repeatCount, 10)))× seamlessly."),
                actionLabel: String(localized: "Loop Audio"),
                systemImage: "repeat",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .blurImageBackground(blurRadius):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.blurImageBackground(targetFiles, blurRadius: blurRadius)
            return StudioExecutionResult(
                summary: String(localized: "Applied portrait bokeh background blur to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Background Blur"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createFlashcardsPDF(title, questions, answers):
            let saved = try StudioAdvancedEngines.createFlashcardsPDF(title: title, questions: questions, answers: answers)
            return StudioExecutionResult(
                summary: String(localized: "Created printable cut-out flashcards PDF with \(min(questions.count, answers.count)) cards (\(saved.filename))."),
                actionLabel: String(localized: "Flashcards PDF"),
                systemImage: "rectangle.on.rectangle.angled",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .extractVideoHighlightClip(clipDurationSeconds):
            let videoFile = files.first(where: { isVideoFile($0) }) ?? files[0]
            let res = try await StudioAdvancedEngines.extractVideoHighlightClip(videoFile, clipDurationSeconds: clipDurationSeconds)
            return StudioExecutionResult(
                summary: String(localized: "Extracted AI-scored highlight clip (\(String(format: "%.1fs", res.startSec))–\(String(format: "%.1fs", res.endSec))) from \(videoFile.filename)."),
                actionLabel: String(localized: "AI Highlight Clip"),
                systemImage: "sparkles.tv",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .createResumeProfilePDF(fullName, headline, contactLine, summary, sectionTitles, sectionBodies):
            let saved = try StudioAdvancedEngines.createResumeOrProfilePDF(
                fullName: fullName,
                headline: headline,
                contactLine: contactLine,
                summary: summary,
                sectionTitles: sectionTitles,
                sectionBodies: sectionBodies
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated clean vector profile/resume PDF (\(saved.filename))."),
                actionLabel: String(localized: "Profile PDF"),
                systemImage: "person.text.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .overlayLogoOnImages(corner):
            let imageFiles = files.filter { isImageFile($0) }
            guard imageFiles.count >= 2 else {
                throw StudioAdvancedEngineError.needsAtLeastTwoImages
            }
            let logoFile = imageFiles.last!
            let photoFiles = Array(imageFiles.dropLast())
            let saved = try await StudioAdvancedEngines.overlayLogoOnImages(photoFiles: photoFiles, logoFile: logoFile, corner: corner)
            return StudioExecutionResult(
                summary: String(localized: "Stamped \(logoFile.filename) onto \(saved.count) photo(s) in \(corner)."),
                actionLabel: String(localized: "Logo Watermark"),
                systemImage: "photo.badge.plus",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createSocialCarouselPNGs(slideHeadlines, slideBodies, theme):
            let saved = try StudioAdvancedEngines.createSocialCarouselPNGs(
                slideHeadlines: slideHeadlines,
                slideBodies: slideBodies,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed \(saved.count) 4:5 social carousel slide PNG(s) in \(theme) theme."),
                actionLabel: String(localized: "Social Carousel"),
                systemImage: "rectangle.stack.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .splitAudioIntoEqualClips(segmentCount):
            let audioFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.splitAudioIntoEqualClips(audioFile, segmentCount: segmentCount)
            return StudioExecutionResult(
                summary: String(localized: "Split \(audioFile.filename) into \(saved.count) equal-length M4A clip(s)."),
                actionLabel: String(localized: "Split Audio"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createVisualBusinessCardPNG(fullName, title, organization, phone, email, website, theme):
            let saved = try StudioAdvancedEngines.createVisualBusinessCardPNG(
                fullName: fullName,
                title: title,
                organization: organization,
                phone: phone,
                email: email,
                website: website,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a printable QR business card PNG for \(fullName)."),
                actionLabel: String(localized: "QR Business Card"),
                systemImage: "person.crop.rectangle.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createCertificateAwardPDF(recipientName, awardTitle, descriptionText, issuer, dateText):
            let saved = try StudioAdvancedEngines.createCertificateAwardPDF(
                recipientName: recipientName,
                awardTitle: awardTitle,
                descriptionText: descriptionText,
                issuer: issuer,
                dateText: dateText
            )
            return StudioExecutionResult(
                summary: String(localized: "Created printable landscape vector certificate PDF for \(recipientName) (\(saved.filename))."),
                actionLabel: String(localized: "Certificate PDF"),
                systemImage: "rosette",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .applyImageDuotone(theme):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageDuotoneEffect(targetFiles, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Applied \(theme) editorial duotone effect to \(saved.count) image(s)."),
                actionLabel: String(localized: "Duotone Art"),
                systemImage: "paintpalette.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createMultiQRLinkCard(title, subtitle, labels, urls, theme):
            let saved = try StudioAdvancedEngines.createMultiQRLinkCardPNG(
                title: title,
                subtitle: subtitle,
                labels: labels,
                urls: urls,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a printable multi-QR link card PNG with \(min(labels.count, urls.count)) QR codes."),
                actionLabel: String(localized: "Multi-QR Link Card"),
                systemImage: "qrcode",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createTimelineInfographic(title, dates, events, theme):
            let saved = try StudioAdvancedEngines.createTimelineInfographicPNG(
                title: title,
                dates: dates,
                events: events,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(min(dates.count, events.count))-milestone visual timeline infographic PNG."),
                actionLabel: String(localized: "Timeline Roadmap"),
                systemImage: "timeline.selection",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImagePixelArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImagePixelArtEffect(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into retro 8-bit pixel art PNG."),
                actionLabel: String(localized: "Pixel Art"),
                systemImage: "squareshape.split.3x3",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .prependPDFCoverPage(title, subtitle, theme):
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let saved = try await StudioAdvancedEngines.prependCoverPageToPDF(
                pdfFile,
                title: title,
                subtitle: subtitle,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Prepended a styled \(theme) cover page to \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Cover Page"),
                systemImage: "doc.richtext.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createComparisonMatrix(title, optionNames, criteria, rows, theme):
            let saved = try StudioAdvancedEngines.createComparisonMatrixPNG(
                title: title,
                optionNames: optionNames,
                criteria: criteria,
                rows: rows,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(optionNames.count)-option comparison matrix PNG (\(saved.filename))."),
                actionLabel: String(localized: "Comparison Matrix"),
                systemImage: "tablecells.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createNotesTemplatePDF(title, style, pageCount):
            let saved = try StudioAdvancedEngines.createNotesTemplatePDF(
                title: title,
                style: style,
                pageCount: pageCount
            )
            return StudioExecutionResult(
                summary: String(localized: "Generated a \(max(1, min(pageCount, 10)))-page printable \(style) notes template PDF (\(saved.filename))."),
                actionLabel: String(localized: "Notes Template PDF"),
                systemImage: "note.text",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImageVintageFilm:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageVintageFilmLook(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Applied 35mm vintage film look with grain and vignette to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Vintage Film"),
                systemImage: "camera.filters",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createWeeklyPlannerPDF(weekTitle, theme):
            let saved = try StudioAdvancedEngines.createWeeklyPlannerPDF(weekTitle: weekTitle, theme: theme)
            return StudioExecutionResult(
                summary: String(localized: "Generated printable A4 landscape weekly planner PDF (\(saved.filename))."),
                actionLabel: String(localized: "Weekly Planner PDF"),
                systemImage: "calendar",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case let .createQuoteCardPNG(quote, author, aspectRatio, theme):
            let saved = try StudioAdvancedEngines.createQuoteCardPNG(
                quote: quote,
                author: author,
                aspectRatio: aspectRatio,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Designed a \(aspectRatio) \(theme) editorial quote card PNG (\(saved.filename))."),
                actionLabel: String(localized: "Quote Card"),
                systemImage: "quote.bubble.fill",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .applyImageComicArt:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageComicArtEffect(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) photo(s) into pop-art comic illustration PNG."),
                actionLabel: String(localized: "Comic Art"),
                systemImage: "sparkles.rectangle.stack.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .createMindMapDiagram(centralTopic, branches, theme):
            let saved = try StudioAdvancedEngines.createMindMapDiagramPNG(
                centralTopic: centralTopic,
                branches: branches,
                theme: theme
            )
            return StudioExecutionResult(
                summary: String(localized: "Rendered a \(min(branches.count, 8))-branch visual mind map PNG (\(saved.filename))."),
                actionLabel: String(localized: "Mind Map"),
                systemImage: "point.3.connected.trianglepath.dotted",
                textOutput: nil,
                outputFiles: [saved],
                completedAt: .now
            )

        case .inspectPDFStructure:
            let pdfFile = files.first(where: { isPDFFile($0) }) ?? files[0]
            let report = try await StudioAdvancedEngines.inspectPDFStructure(pdfFile)
            return StudioExecutionResult(
                summary: String(localized: "Inspected page structure and table of contents for \(pdfFile.filename)."),
                actionLabel: String(localized: "PDF Structure"),
                systemImage: "list.bullet.indent",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case .applyImageTiltShift:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.applyImageTiltShiftMiniature(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Applied tilt-shift miniature depth-of-field effect to \(saved.count) photo(s)."),
                actionLabel: String(localized: "Tilt-Shift"),
                systemImage: "camera.aperture",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case let .pickBestPhotos(topCount):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.pickBestPhotos(targetFiles, topCount: topCount)
            return StudioExecutionResult(
                summary: String(localized: "Selected top \(res.outputs.count) photo(s) using Vision Aesthetics & Face Quality."),
                actionLabel: String(localized: "Best Photos"),
                systemImage: "star.bubble.fill",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .straightenHorizon:
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.straightenPhotoHorizon(targetFiles)
            return StudioExecutionResult(
                summary: String(localized: "Auto-leveled horizon on \(res.correctedCount) of \(res.outputs.count) photo(s) with Vision."),
                actionLabel: String(localized: "Auto-Straighten"),
                systemImage: "level.fill",
                textOutput: res.summaryLines.joined(separator: "\n"),
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .highlightPDFKeywords(keywords):
            guard let pdfFile = files.first(where: { isPDFFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a PDF document")
            }
            let res = try await StudioAdvancedEngines.highlightPDFKeywords(pdfFile, keywords: keywords)
            let pageSummary = res.matchedPages.isEmpty
                ? String(localized: "No matching keywords found.")
                : String(localized: "Highlighted \(res.matchCount) match(es) across page(s) \(res.matchedPages.map(String.init).joined(separator: ", ")).")
            return StudioExecutionResult(
                summary: pageSummary,
                actionLabel: String(localized: "Highlight PDF"),
                systemImage: "highlighter",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .classifyAudioSounds:
            guard let targetFile = files.first(where: { isAudioFile($0) || isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("an audio or video file")
            }
            let report = try await StudioAdvancedEngines.classifyAudioSounds(targetFile)
            return StudioExecutionResult(
                summary: String(localized: "Classified on-device sound events in \(targetFile.filename) with SoundAnalysis."),
                actionLabel: String(localized: "Sound Analysis"),
                systemImage: "waveform.badge.magnifyingglass",
                textOutput: report,
                outputFiles: [],
                completedAt: .now
            )

        case let .findSimilarPhotos(maxDistance):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let res = try await StudioAdvancedEngines.findSimilarPhotos(targetFiles, maxDistance: maxDistance)
            let summaryText = res.duplicateGroupsCount == 0
                ? String(localized: "All \(res.outputs.count) photos are visually unique.")
                : String(localized: "Found \(res.duplicateGroupsCount) similar group(s) and kept \(res.outputs.count) best unique photo(s).")
            return StudioExecutionResult(
                summary: summaryText,
                actionLabel: String(localized: "Find Similar Photos"),
                systemImage: "photo.stack.fill",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case let .detectVideoScenes(sensitivity, exportKeyframes):
            guard let videoFile = files.first(where: { isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a video file")
            }
            let res = try await StudioAdvancedEngines.detectVideoScenes(
                videoFile,
                sensitivity: sensitivity,
                exportKeyframes: exportKeyframes
            )
            return StudioExecutionResult(
                summary: String(localized: "Detected \(res.sceneCount) scene/slide transition(s) in \(videoFile.filename) with Vision FeaturePrint."),
                actionLabel: String(localized: "Video Scenes"),
                systemImage: "film.stack",
                textOutput: res.reportText,
                outputFiles: res.outputs,
                completedAt: .now
            )

        case .extractTableToCSV:
            let res = try await StudioAdvancedEngines.extractTableToCSV(files)
            return StudioExecutionResult(
                summary: String(localized: "Extracted \(res.rowCount) table row(s) with Vision OCR into \(res.output.filename)."),
                actionLabel: String(localized: "Table to CSV"),
                systemImage: "tablecells.fill",
                textOutput: res.markdownPreview,
                outputFiles: [res.output],
                completedAt: .now
            )

        case .makeSearchablePDF:
            guard let pdfFile = files.first(where: { isPDFFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a PDF document")
            }
            let res = try await StudioAdvancedEngines.createSearchablePDF(pdfFile)
            let msg = res.ocrPageCount > 0
                ? String(localized: "Embedded searchable Vision OCR text across \(res.ocrPageCount) page(s) (\(res.totalBlocks) blocks).")
                : String(localized: "This PDF already contains selectable digital text.")
            return StudioExecutionResult(
                summary: msg,
                actionLabel: String(localized: "Searchable OCR PDF"),
                systemImage: "doc.text.viewfinder",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .upscaleImages(scaleFactor, denoise):
            let imageFiles = files.filter { isImageFile($0) }
            let targetFiles = imageFiles.isEmpty ? files : imageFiles
            let saved = try await StudioAdvancedEngines.upscaleAndEnhanceImages(
                targetFiles,
                scaleFactor: scaleFactor,
                denoise: denoise
            )
            let factorStr = scaleFactor.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(scaleFactor))×" : String(format: "%.1f×", scaleFactor)
            return StudioExecutionResult(
                summary: String(localized: "Upscaled and denoised \(saved.count) image(s) by \(factorStr) on GPU."),
                actionLabel: String(localized: "Upscale \(factorStr)"),
                systemImage: "sparkles.rectangle.stack",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .removeVideoSilence:
            guard let videoFile = files.first(where: { isVideoFile($0) }) ?? files.first else {
                throw StudioAdvancedEngineError.missingRequiredFile("a video file")
            }
            let res = try await StudioAdvancedEngines.removeVideoSilence(videoFile)
            return StudioExecutionResult(
                summary: String(localized: "Removed \(String(format: "%.1fs", res.removedSeconds)) of silent pauses across \(res.keptSegments) active segment(s)."),
                actionLabel: String(localized: "Jump-Cut Silence"),
                systemImage: "scissors",
                textOutput: nil,
                outputFiles: [res.output],
                completedAt: .now
            )

        case let .runCustomFFmpeg(request):
            let saved = try await StudioAdvancedEngines.runCustomFFmpegPipeline(files, request: request)
            let extLabel = request.outputExtension.uppercased()
            return StudioExecutionResult(
                summary: String(localized: "Processed \(saved.count) file(s) with custom FFmpeg pipeline (\(extLabel))."),
                actionLabel: String(localized: "Custom FFmpeg"),
                systemImage: "terminal.fill",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )

        case .smartConvert:
            let intent = SmartConvertMediaIntent()
            intent.inputFiles = files
            intent.request = originalPrompt
            let result = try await intent.perform()
            donate(intent)
            let saved = try persistIntentFiles(result.value ?? [])
            return StudioExecutionResult(
                summary: String(localized: "Converted \(saved.count) file(s) using Smart Convert."),
                actionLabel: String(localized: "Smart Convert"),
                systemImage: "sparkles",
                textOutput: nil,
                outputFiles: saved,
                completedAt: .now
            )
        }
    }

    nonisolated static func isImageFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isImageInputURL(url)
        }
        if let type = file.type, type.conforms(to: .image) && !type.conforms(to: .gif) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp"].contains(ext)
    }

    nonisolated static func isVideoFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return ContentViewModelSupport.isVideoInputURL(url)
        }
        if let type = file.type, type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "mkv", "webm", "avi", "ts", "m2ts", "flv", "wmv"].contains(ext)
    }

    nonisolated static func isPureAudioURL(_ url: URL) -> Bool {
        ContentViewModelSupport.isAudioInputURL(url) && !ContentViewModelSupport.isVideoInputURL(url)
    }

    nonisolated static func isAudioFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL {
            return isPureAudioURL(url)
        }
        if isVideoFile(file) {
            return false
        }
        if let type = file.type, type.conforms(to: .audio) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "aiff", "caf"].contains(ext)
    }

    nonisolated static func isPDFFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, url.pathExtension.lowercased() == "pdf" {
            return true
        }
        if let type = file.type, type.conforms(to: .pdf) {
            return true
        }
        return URL(filePath: file.filename).pathExtension.lowercased() == "pdf"
    }

    private nonisolated static let supportedTextExtensions: Set<String> = [
        "txt", "md", "markdown", "srt", "vtt", "json", "csv", "tsv", "xml", "log",
        "yaml", "yml", "html", "htm", "css", "js", "jsx", "ts", "tsx", "swift", "py", "sh", "sql", "ini", "toml",
        "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "gpx", "geojson", "kml", "lrc",
        "diff", "patch", "plist", "xcstrings", "mmd", "mermaid"
    ]

    nonisolated static func isTextDocumentURL(_ url: URL) -> Bool {
        supportedTextExtensions.contains(url.pathExtension.lowercased())
    }

    nonisolated static func isTextDocumentFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, isTextDocumentURL(url) {
            return true
        }
        if let type = file.type, type.conforms(to: .plainText) || type.conforms(to: .json) || type.conforms(to: .commaSeparatedText) {
            return true
        }
        let ext = URL(filePath: file.filename).pathExtension.lowercased()
        return supportedTextExtensions.contains(ext)
    }

    nonisolated static func isZIPURL(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip"
    }

    nonisolated static func isZIPFile(_ file: IntentFile) -> Bool {
        if let url = file.fileURL, isZIPURL(url) {
            return true
        }
        if let type = file.type, type.conforms(to: .zip) {
            return true
        }
        return URL(filePath: file.filename).pathExtension.lowercased() == "zip"
    }

    private nonisolated static func donate<I: AppIntent>(_ intent: I) {
        Task.detached(priority: .utility) {
            _ = try? await IntentDonationManager.shared.donate(intent: intent)
        }
    }

    /// Copies intent outputs into a stable Studio outputs folder so they remain accessible for
    /// Quick Look, Finder reveal, ShareLink, and fileExporter after the intent finishes.
    private nonisolated static func persistIntentFiles(_ intentFiles: [IntentFile]) throws -> [StudioOutputFile] {
        let studioDir = URL.temporaryDirectory
            .appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: studioDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [StudioOutputFile] = []
        for file in intentFiles {
            let ext = URL(filePath: file.filename).pathExtension.isEmpty
                ? (file.type?.preferredFilenameExtension ?? "bin")
                : URL(filePath: file.filename).pathExtension
            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "output" : stem
            let destURL = studioDir.appending(
                path: "\(safeStem)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            if let srcURL = file.fileURL, FileManager.default.fileExists(atPath: srcURL.path(percentEncoded: false)) {
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.copyItem(at: srcURL, to: destURL)
            } else {
                try file.data.write(to: destURL, options: .atomic)
            }

            let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            outputs.append(
                StudioOutputFile(
                    url: destURL,
                    filename: file.filename,
                    sizeBytes: size,
                    fileExtension: ext.uppercased()
                )
            )
        }
        return outputs
    }
}

// MARK: - Native Studio Media Operations (Mute, Mux Video+Audio, CoreImage Filters & Rotate/Flip)

private enum StudioNativeError: LocalizedError {
    case missingVideoAndAudioPair
    case noVideoTrackFound
    case exportFailed
    case imageProcessingFailed

    var errorDescription: String? {
        switch self {
        case .missingVideoAndAudioPair:
            String(localized: "Attach at least one video file and one audio file to combine them.")
        case .noVideoTrackFound:
            String(localized: "No video track was found in the selected file.")
        case .exportFailed:
            String(localized: "Could not export the processed media file.")
        case .imageProcessingFailed:
            String(localized: "Could not process one or more image files.")
        }
    }
}

private enum StudioNativeMediaOperations {
    nonisolated static func muteVideos(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        var outputs: [StudioOutputFile] = []
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "mp4")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "muted" : stem
            let destURL = outputDir.appending(
                path: "\(safeStem)_muted_\(UUID().uuidString.prefix(6)).mp4",
                directoryHint: .notDirectory
            )

            try await SecurityScopedResourceAccess.withAccess(to: src.url) {
                let asset = AVURLAsset(url: src.url)
                let duration = try await asset.load(.duration)
                guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                    throw StudioNativeError.noVideoTrackFound
                }

                let composition = AVMutableComposition()
                guard let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                    throw StudioNativeError.exportFailed
                }
                try compVideo.insertTimeRange(
                    CMTimeRange(start: .zero, duration: duration),
                    of: videoTrack,
                    at: .zero
                )
                compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

                if let passthrough = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) {
                    passthrough.shouldOptimizeForNetworkUse = true
                    if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                        return
                    }
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                }

                guard let fallback = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioNativeError.exportFailed
                }
                fallback.shouldOptimizeForNetworkUse = true
                try await fallback.export(to: destURL, as: .mp4)
            }

            let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            outputs.append(
                StudioOutputFile(
                    url: destURL,
                    filename: "\(safeStem)_muted.mp4",
                    sizeBytes: size,
                    fileExtension: "MP4"
                )
            )
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }
        return outputs
    }

    nonisolated static func muxVideo(_ videoFile: IntentFile, withAudio audioFile: IntentFile) async throws -> StudioOutputFile {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let videoSrc = try materialize(videoFile, fallbackExtension: "mp4")
        let audioSrc = try materialize(audioFile, fallbackExtension: "m4a")
        defer {
            if videoSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: videoSrc.url) }
            if audioSrc.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: audioSrc.url) }
        }

        let stem = URL(filePath: videoFile.filename).deletingPathExtension().lastPathComponent
        let safeStem = stem.isEmpty ? "combined" : stem
        let destURL = outputDir.appending(
            path: "\(safeStem)_audio_\(UUID().uuidString.prefix(6)).mp4",
            directoryHint: .notDirectory
        )

        try await SecurityScopedResourceAccess.withAccess(to: videoSrc.url) {
            try await SecurityScopedResourceAccess.withAccess(to: audioSrc.url) {
                let videoAsset = AVURLAsset(url: videoSrc.url)
                let audioAsset = AVURLAsset(url: audioSrc.url)

                let videoDuration = try await videoAsset.load(.duration)
                let audioDuration = try await audioAsset.load(.duration)
                guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first else {
                    throw StudioNativeError.noVideoTrackFound
                }
                guard let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first else {
                    throw StudioNativeError.missingVideoAndAudioPair
                }

                let composition = AVMutableComposition()
                guard let compVideo = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ),
                let compAudio = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else {
                    throw StudioNativeError.exportFailed
                }

                try compVideo.insertTimeRange(
                    CMTimeRange(start: .zero, duration: videoDuration),
                    of: videoTrack,
                    at: .zero
                )
                compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

                let audioInsertDuration = CMTimeMinimum(videoDuration, audioDuration)
                try compAudio.insertTimeRange(
                    CMTimeRange(start: .zero, duration: audioInsertDuration),
                    of: audioTrack,
                    at: .zero
                )

                if let passthrough = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) {
                    passthrough.shouldOptimizeForNetworkUse = true
                    if (try? await passthrough.export(to: destURL, as: .mp4)) != nil {
                        return
                    }
                    try? OutputPathUtilities.removeFileIfExists(at: destURL)
                }

                guard let fallback = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                    throw StudioNativeError.exportFailed
                }
                fallback.shouldOptimizeForNetworkUse = true
                try await fallback.export(to: destURL, as: .mp4)
            }
        }

        let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        return StudioOutputFile(
            url: destURL,
            filename: "\(safeStem)_with_audio.mp4",
            sizeBytes: size,
            fileExtension: "MP4"
        )
    }

    nonisolated static func applyImageFilter(
        _ style: StudioImageFilterStyle,
        to files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "jpg")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "filtered" : stem
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let destURL = outputDir.appending(
                path: "\(safeStem)_\(style.rawValue)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let succeeded: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseImage = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else {
                    return false
                }
                var processed = baseImage

                switch style {
                case .mono:
                    if let filter = CIFilter(name: "CIPhotoEffectMono") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .vivid:
                    if let filter = CIFilter(name: "CIVibrance") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(0.65, forKey: kCIInputAmountKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .warm:
                    if let filter = CIFilter(name: "CITemperatureAndTint") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(CIVector(x: 7800, y: 0), forKey: "inputNeutral")
                        filter.setValue(CIVector(x: 6500, y: 0), forKey: "inputTargetNeutral")
                        if let out = filter.outputImage { processed = out }
                    }
                case .sepia:
                    if let filter = CIFilter(name: "CISepiaTone") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(0.8, forKey: kCIInputIntensityKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .autoEnhance:
                    for filter in processed.autoAdjustmentFilters() {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        if let out = filter.outputImage { processed = out }
                    }
                case .blur:
                    if let filter = CIFilter(name: "CIGaussianBlur") {
                        filter.setValue(processed.clampedToExtent(), forKey: kCIInputImageKey)
                        filter.setValue(6.0, forKey: kCIInputRadiusKey)
                        if let out = filter.outputImage?.cropped(to: baseImage.extent) { processed = out }
                    }
                case .sharpen:
                    if let filter = CIFilter(name: "CIUnsharpMask") {
                        filter.setValue(processed, forKey: kCIInputImageKey)
                        filter.setValue(2.5, forKey: kCIInputRadiusKey)
                        filter.setValue(0.65, forKey: kCIInputIntensityKey)
                        if let out = filter.outputImage { processed = out }
                    }
                }

                guard let cgImage = ciContext.createCGImage(processed, from: baseImage.extent) else {
                    return false
                }
                return writeCGImage(cgImage, to: destURL, utType: utType)
            }

            if succeeded {
                let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                outputs.append(
                    StudioOutputFile(
                        url: destURL,
                        filename: "\(safeStem)_\(style.rawValue).\(ext)",
                        sizeBytes: size,
                        fileExtension: ext.uppercased()
                    )
                )
            }
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }

        if outputs.isEmpty { throw StudioNativeError.imageProcessingFailed }
        return outputs
    }

    nonisolated static func rotateOrFlipImages(
        _ files: [IntentFile],
        clockwiseDegrees: Int,
        flipHorizontal: Bool,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [StudioOutputFile] {
        let outputDir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true, attributes: nil)

        let ciContext = CIContext()
        var outputs: [StudioOutputFile] = []

        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            let src = try materialize(file, fallbackExtension: "png")
            defer {
                if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) }
            }

            let stem = URL(filePath: file.filename).deletingPathExtension().lastPathComponent
            let safeStem = stem.isEmpty ? "edited" : stem
            let ext = src.url.pathExtension.lowercased() == "png" ? "png" : "jpg"
            let utType: UTType = ext == "png" ? .png : .jpeg
            let suffix = flipHorizontal ? "flipped" : "rot\(clockwiseDegrees)"
            let destURL = outputDir.appending(
                path: "\(safeStem)_\(suffix)_\(UUID().uuidString.prefix(6)).\(ext)",
                directoryHint: .notDirectory
            )

            let succeeded: Bool = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let baseImage = CIImage(contentsOf: src.url, options: [.applyOrientationProperty: true]) else {
                    return false
                }
                let orientation: CGImagePropertyOrientation
                if flipHorizontal {
                    orientation = .upMirrored
                } else {
                    switch ((clockwiseDegrees % 360) + 360) % 360 {
                    case 90: orientation = .right
                    case 180: orientation = .down
                    case 270: orientation = .left
                    default: orientation = .up
                    }
                }
                let transformed = baseImage.oriented(orientation)
                guard let cgImage = ciContext.createCGImage(transformed, from: transformed.extent) else {
                    return false
                }
                return writeCGImage(cgImage, to: destURL, utType: utType)
            }

            if succeeded {
                let size = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                outputs.append(
                    StudioOutputFile(
                        url: destURL,
                        filename: "\(safeStem)_\(suffix).\(ext)",
                        sizeBytes: size,
                        fileExtension: ext.uppercased()
                    )
                )
            }
            onSubProgress?(Double(index + 1) / Double(max(1, files.count)))
        }

        if outputs.isEmpty { throw StudioNativeError.imageProcessingFailed }
        return outputs
    }

    private nonisolated static func materialize(
        _ file: IntentFile,
        fallbackExtension: String
    ) throws -> (url: URL, ownsTemp: Bool) {
        if let fileURL = file.fileURL {
            return (fileURL, false)
        }
        let ext = URL(filePath: file.filename).pathExtension.isEmpty
            ? (file.type?.preferredFilenameExtension ?? fallbackExtension)
            : URL(filePath: file.filename).pathExtension
        let tempURL = OutputPathUtilities.workingDirectoryURL()
            .appending(path: "studio_native_\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: tempURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private nonisolated static func writeCGImage(_ cgImage: CGImage, to url: URL, utType: UTType) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil) else {
            return false
        }
        let props: [CFString: Any] = utType == .png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.92]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}

// MARK: - Studio Action Catalog & Deterministic Fallback Router

nonisolated enum StudioResolvedAction: Sendable {
    case removeBackground(cropToSubject: Bool)
    case extractTextOCR(timestampSeconds: Double?)
    case pickBestThumbnail(format: ThumbnailImageFormatChoice)
    case extractMultipleFrames(count: Int, format: ThumbnailImageFormatChoice)
    case smartCrop(aspectRatio: SmartCropAspectRatioChoice, format: ThumbnailImageFormatChoice)
    case trimVideo(startSeconds: Double, endSeconds: Double)
    case changeVideoSpeed(speed: VideoPlaybackSpeedChoice)
    case mergeVideoClips
    case muteVideo
    case muxVideoAndAudio
    case applyImageFilter(style: StudioImageFilterStyle)
    case rotateOrFlipImages(degrees: Int, flipHorizontal: Bool)
    case resizeImages(resolution: MediaResolutionChoice, format: ImageOutputFormatChoice, quality: ImageQualityChoice)
    case applyPreset(preset: ConversionUseCasePreset)
    case transcribeSpeech(languageCode: String?)
    case generateSubtitlesSRT(languageCode: String?)
    case combineImagesToPDF(documentName: String?)
    case renderPDFToImages(format: ThumbnailImageFormatChoice, startPage: Int? = nil, endPage: Int? = nil)
    case mergePDFs
    case extractPDFText(startPage: Int? = nil, endPage: Int? = nil)
    case compressPDF
    case createImageCollage(format: ThumbnailImageFormatChoice)
    case watermarkImages(text: String)
    case createSlideshowVideo(secondsPerPhoto: Double)
    case mergeAudioClips
    case trimAudio(startSeconds: Double, endSeconds: Double)
    case rotateVideo(degrees: Int)
    case extractPDFPages(startPage: Int?, endPage: Int?, splitIndividually: Bool)
    case createZIPArchive(archiveName: String?)
    case padImagesToAspectRatio(aspectRatio: String, backgroundStyle: String)
    case adjustAudioVolume(volumeMultiplier: Float, fadeInSeconds: Double, fadeOutSeconds: Double)
    case blurFacesInImages(mosaic: Bool)
    case scanBarcodes
    case generateQRCode(content: String)
    case createVideoStoryboard(frameCount: Int, format: ThumbnailImageFormatChoice)
    case captureVideoFrameAt(timestampSeconds: Double, format: ThumbnailImageFormatChoice)
    case modifyPDFPages(reverseOrder: Bool, removePageNumber: Int?)
    case readTextDocument(searchQuery: String? = nil, startLine: Int? = nil, lineCount: Int? = nil)
    case extractColorPalette(colorCount: Int)
    case reframeVideo(aspectRatio: String, backgroundStyle: String)
    case watermarkPDF(text: String)
    case createWaveformVideo(title: String?)
    case mixBackgroundMusic(musicVolume: Float)
    case replaceImageBackgroundColor(hexColor: String)
    case rotatePDFPages(degrees: Int)
    case createSideBySideComparison(format: ThumbnailImageFormatChoice)
    case createGradientPoster(title: String, subtitle: String?, aspectRatio: String, theme: String)
    case loopVideo(repeatCount: Int)
    case classifyImages
    case createAppIconSet
    case addVideoTextOverlay(text: String, position: String)
    case stitchImagesVertically(format: ThumbnailImageFormatChoice)
    case encryptPDF(password: String)
    case createRingtoneM4R(startSeconds: Double, durationSeconds: Double)
    case createScreenshotMockup(theme: String)
    case batchRenameFiles(prefix: String?, suffix: String?, startNumber: Int, lowercaseSlug: Bool)
    case decryptPDF(password: String)
    case splitVideoIntoEqualClips(segmentCount: Int)
    case createImageContactSheetPDF(columns: Int)
    case synthesizeSpeechAudio(text: String, languageCode: String?)
    case computeFileChecksums
    case inspectPhotoEXIF
    case createPrivacySafeImages(mosaicFaces: Bool)
    case proAutoEnhanceImages
    case enhanceVoiceClarity
    case trimImageMargins
    case analyzePhotoQuality
    case separateImageSubjects
    case analyzeAudioSpectrum
    case convertDocumentToMarkdown
    case translateFileWithAppleTranslation(targetLanguage: String, bilingualSubtitles: Bool)
    case generateImagePlaygroundArt(concept: String, style: String)
    case tagContentWithAppleIntelligence
    case extractStructuredDocumentJSON
    case generateMediaChaptersAndBrief
    case applyStudioPortraitBackdrop(style: String)
    case compareDocumentsWithAI
    case applySelectiveColorPop
    case auditDocumentRisksAndActions
    case generateSocialCropPack
    case draftShareMessage(toneHint: String?)
    case enhanceCleanDocumentScan(monochrome: Bool)
    case extractCalendarEventFromContent
    case generateSmartVideoThumbnailPack(count: Int)
    case generateInteractiveStudySheetHTML
    case applyCinematicDepthFocus(blurRadius: Double)
    case generateDepthCoverPoster(headline: String?, subtitle: String?)
    case generateInteractiveBriefingHTML
    case generateProductStudioPackshot(style: String)
    case extractExpenseLedgerCSV
    case createAudiogramQuoteVideo
    case generateInteractiveDataDashboardHTML
    case generateTravelPhotoJournalHTML
    case generateBrandColorSystemHTML
    case generateInteractivePodcastShowNotesHTML
    case generateInteractiveVideoStoryboardHTML
    case generateUIDesignAuditHTML
    case extractSoundEventHighlightClip(targetSoundHint: String?)
    case generateSpatialParallaxCardHTML
    case generateInteractiveKnowledgeGraphHTML
    case generateSpokenAudioBriefing
    case generateSpatial3DUSDZ
    case generateTwoHostAIPodcast
    case generateGeospatialRouteGPX
    case generateCodeArchitectureBlueprintHTML
    case vectorizeImageToSVG(colorLayers: Int)
    case publishEBookEPUB
    case extractCinematicLUT
    case applyColorLUT(intensity: Double)
    case createBeatSyncedVisualizerVideo
    case generateInteractiveKanbanHTML
    case transcribeAudioToMIDI
    case renderMIDIToAudio(timbre: String)
    case separateAudioStems(mode: String)
    case renderSpatial3DAudio(preset: String)
    case createDepthParallaxVideo(motionStyle: String)
    case generateFontSpecimenStudio
    case synthesizeMultiDocumentResearchMatrix
    case generateHapticPatternAHAP(preset: String)
    case createDynamicAppearanceWallpaperHEIC
    case analyzeBodyPoseBiomechanics(style: String)
    case createSyncedLyricVideo(aspect: String)
    case convertToLRCLyrics
    case masterOrStyleAudio(preset: String, targetLUFS: Double)
    case exportSQLiteStudioReport(format: String, tableFilter: String?)
    case extractColorSwatchASE(swatchCount: Int)
    case developCameraRAW(preset: String, exposureEV: Double, outputFormat: String)
    case createWalletPassPKPass(styleHint: String?, titleHint: String?, promptContext: String?)
    case generateMusicXMLScore(titleHint: String?, transposeSemitones: Int)
    case generateAnkiFlashcardDeck(deckTitle: String?, cardCount: Int, promptTopic: String?)
    case createComputationalLongExposure(mode: String, frameCount: Int, stabilize: Bool)
    case generateUnifiedDiffPatch(contextLines: Int)
    case convertOrAuditPlistOrCatalog(targetFormat: String)
    case createOrConvertExcelXLSX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case createOrConvertWordDOCX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case encryptOrDecryptVault(mode: String, passphrase: String?, hint: String?)
    case applyOrInspectInvisibleImageSeal(mode: String, message: String?, author: String?)
    case inspectOrConvertCertificate(targetFormat: String)
    case processOrCreateJupyterNotebook(targetFormat: String, promptTopic: String?)
    case processEmailEML(mode: String)
    case analyzeAudioSpectrogram(colorMap: String, scale: String)
    case createOrInspectComicCBZ(titleHint: String?, isMangaRTL: Bool)
    case createOrInspectMermaidDiagram(diagramType: String, promptTopic: String?)
    case convertStructuredConfig(targetFormat: String)
    case createOrConvertPresentationPPTX(targetFormat: String, theme: String, slideCount: Int, titleHint: String?, promptTopic: String?)
    case generateOrConvertChordPro(targetFormat: String, transposeSemitones: Int, titleHint: String?, promptTopic: String?)
    case createOrConvertMindMapOPML(targetFormat: String, titleHint: String?, promptTopic: String?)
    case extractOrConvertBibliography(targetFormat: String, citationStyle: String, promptTopic: String?)
    case auditOrSanitizeHARTrace(mode: String)
    case inspectOrConvertICCProfile(mode: String, targetProfileName: String)
    case generateOrConvertLaTeX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case buildOrParseRSSFeed(targetFormat: String, titleHint: String?, authorHint: String?, promptTopic: String?)
    case sculptImageTo3DSTL(mode: String, widthMM: Double, maxDepthMM: Double, isolateSubject: Bool)
    case smartAutoRenameFiles
    case addPDFPageNumbers
    case generateDataChart(title: String, labels: [String], values: [Double], horizontal: Bool)
    case createCircularAvatar(size: Int)
    case convertStructuredData(targetFormat: String)
    case analyzeStructuredData(groupByColumn: String?, valueColumn: String?)
    case replaceTextInDocument(find: String, replaceWith: String, caseSensitive: Bool)
    case shiftSubtitleTiming(offsetSeconds: Double)
    case createPolaroidFrame(caption: String?)
    case convertImageToBase64DataURI
    case changeAudioSpeed(speedMultiplier: Double)
    case applyImageRoundedCorners(cornerRadiusPercent: Double)
    case applyVideoFilter(style: StudioImageFilterStyle)
    case createAnimatedGIFFromImages(frameDelaySeconds: Double)
    case createSplitScreenVideo
    case createPictureInPictureVideo(corner: String)
    case renderAudioWaveformPNG(title: String?)
    case extractZIPArchive
    case addVideoFadeInOut(fadeInSeconds: Double, fadeOutSeconds: Double)
    case createIntroTitleVideo(title: String, subtitle: String?, aspectRatio: String, theme: String, durationSeconds: Double)
    case mergeTextDocuments
    case splitImageIntoGrid(columns: Int, rows: Int)
    case stripSubtitleTimestamps
    case scanDocumentPerspective(enhanceContrast: Bool)
    case stitchImagesHorizontally(format: ThumbnailImageFormatChoice)
    case generateBarcode(content: String, symbology: String)
    case cropVideoToAspectRatio(aspectRatio: String)
    case normalizeAudioLoudness
    case redactSensitiveText(keywords: [String])
    case flipVideoHorizontally
    case trimAudioSilence
    case adjustImageColor(brightness: Double, contrast: Double, saturation: Double)
    case createBoomerangVideo
    case createDieCutStickers(borderWidth: Int)
    case crossfadeAudioClips(crossfadeSeconds: Double)
    case createDarkModePDF
    case watermarkImagesTiled(text: String)
    case createCalendarICS(title: String, startISO: String, endISO: String?, location: String?, notes: String?)
    case createContactVCard(fullName: String, organization: String?, title: String?, phone: String?, email: String?, website: String?, notes: String?)
    case createPDFTwoUpHandout
    case createTitleThumbnail(title: String, subtitle: String?)
    case createWiFiQRCodeCard(ssid: String, password: String?, security: String)
    case createImageBorderFrame(borderPercent: Double, colorHex: String)
    case overlayLogoOnVideo(corner: String)
    case createPassportIDPhotoSheet
    case stripPDFMetadata
    case createPresentationSlidesPDF(deckTitle: String, subtitle: String?, slideTitles: [String], slideBullets: [String], theme: String)
    case extractSignaturePNG
    case generatePieChart(title: String, labels: [String], values: [Double])
    case inspectZIPContents
    case signPDFWithImage(pageNumber: Int?, corner: String)
    case generateLineChart(title: String, labels: [String], values: [Double])
    case addPDFHeaderFooter(headerText: String?, footerText: String?)
    case burnSubtitlesOnVideo
    case createInvoicePDF(title: String, issuer: String?, client: String?, itemNames: [String], itemAmounts: [Double], currency: String, notes: String?)
    case compareTextDocuments
    case reverseVideo
    case createColoringPageLineArt
    case createChecklistPDF(title: String, items: [String], subtitle: String?)
    case loopAudio(repeatCount: Int)
    case blurImageBackground(blurRadius: Double)
    case createFlashcardsPDF(title: String, questions: [String], answers: [String])
    case extractVideoHighlightClip(clipDurationSeconds: Double)
    case createResumeProfilePDF(fullName: String, headline: String?, contactLine: String?, summary: String?, sectionTitles: [String], sectionBodies: [String])
    case overlayLogoOnImages(corner: String)
    case createSocialCarouselPNGs(slideHeadlines: [String], slideBodies: [String], theme: String)
    case splitAudioIntoEqualClips(segmentCount: Int)
    case createVisualBusinessCardPNG(fullName: String, title: String?, organization: String?, phone: String?, email: String?, website: String?, theme: String)
    case createCertificateAwardPDF(recipientName: String, awardTitle: String, descriptionText: String?, issuer: String?, dateText: String?)
    case applyImageDuotone(theme: String)
    case createMultiQRLinkCard(title: String, subtitle: String?, labels: [String], urls: [String], theme: String)
    case createTimelineInfographic(title: String, dates: [String], events: [String], theme: String)
    case applyImagePixelArt
    case prependPDFCoverPage(title: String, subtitle: String?, theme: String)
    case createComparisonMatrix(title: String, optionNames: [String], criteria: [String], rows: [String], theme: String)
    case createNotesTemplatePDF(title: String?, style: String, pageCount: Int)
    case applyImageVintageFilm
    case createWeeklyPlannerPDF(weekTitle: String?, theme: String)
    case createQuoteCardPNG(quote: String, author: String?, aspectRatio: String, theme: String)
    case applyImageComicArt
    case createMindMapDiagram(centralTopic: String, branches: [String], theme: String)
    case inspectPDFStructure
    case applyImageTiltShift
    case pickBestPhotos(topCount: Int)
    case straightenHorizon
    case highlightPDFKeywords(keywords: [String])
    case classifyAudioSounds
    case findSimilarPhotos(maxDistance: Float)
    case detectVideoScenes(sensitivity: Float, exportKeyframes: Bool)
    case extractTableToCSV
    case makeSearchablePDF
    case upscaleImages(scaleFactor: Double, denoise: Bool)
    case removeVideoSilence
    case stripMetadata(format: ThumbnailImageFormatChoice)
    case compressVideoToTargetSize(targetMB: Double)
    case createGIF(resolution: MediaResolutionChoice, fps: VideoFrameRateChoice, speed: GIFSpeedChoice)
    case remuxVideo(container: RemuxContainerChoice)
    case extractAudio(format: AudioOutputFormatChoice)
    case compareFiles
    case checkCompatibility(targetFormat: String)
    case extractAnimatedImageFrames(maxFrames: Int)
    case redactSensitiveDocument
    case analyzeDocumentTextMetrics
    case stampPhotoDateOverlay(customDateText: String?)
    case analyzeDocumentSentiment
    case inspectBatch
    case convertMixedBatch(videoFormat: VideoOutputFormatChoice, imageFormat: ImageOutputFormatChoice, audioFormat: AudioOutputFormatChoice)
    case runCustomFFmpeg(request: StudioCustomFFmpegRequest)
    case smartConvert

    /// Returns `false` for standalone creation actions that work with zero attached files.
    nonisolated var requiresInputFiles: Bool {
        switch self {
        case .generateQRCode,
             .createGradientPoster,
             .synthesizeSpeechAudio,
             .generateDataChart,
             .createIntroTitleVideo,
             .generateBarcode,
             .createCalendarICS,
             .createContactVCard,
             .createWiFiQRCodeCard,
             .createPresentationSlidesPDF,
             .generatePieChart,
             .generateLineChart,
             .createInvoicePDF,
             .createChecklistPDF,
             .createFlashcardsPDF,
             .createResumeProfilePDF,
             .createSocialCarouselPNGs,
             .createVisualBusinessCardPNG,
             .createCertificateAwardPDF,
             .createMultiQRLinkCard,
             .createTimelineInfographic,
             .createComparisonMatrix,
             .createNotesTemplatePDF,
             .createWeeklyPlannerPDF,
             .createQuoteCardPNG,
             .createMindMapDiagram,
             .generateImagePlaygroundArt,
             .generateAnkiFlashcardDeck,
             .createWalletPassPKPass,
             .createOrConvertExcelXLSX,
             .createOrConvertWordDOCX,
             .createOrInspectMermaidDiagram,
             .createOrConvertPresentationPPTX,
             .generateOrConvertChordPro,
             .createOrConvertMindMapOPML,
             .extractOrConvertBibliography,
             .inspectOrConvertICCProfile,
             .generateOrConvertLaTeX,
             .buildOrParseRSSFeed:
            return false
        default:
            return true
        }
    }

    nonisolated var progressLabel: String {
        switch self {
        case .removeBackground: String(localized: "Removing background with Vision…")
        case .extractTextOCR: String(localized: "Extracting text with Vision OCR…")
        case .pickBestThumbnail: String(localized: "Scoring frames with Vision Aesthetics…")
        case .extractMultipleFrames: String(localized: "Extracting video frames…")
        case .smartCrop: String(localized: "Smart-cropping around subject…")
        case .trimVideo: String(localized: "Trimming video clip…")
        case .changeVideoSpeed: String(localized: "Adjusting video playback speed…")
        case .mergeVideoClips: String(localized: "Merging video clips…")
        case .muteVideo: String(localized: "Removing audio track…")
        case .muxVideoAndAudio: String(localized: "Combining video and audio tracks…")
        case let .applyImageFilter(style): String(localized: "Applying \(style.displayLabel) filter…")
        case let .rotateOrFlipImages(_, flip): flip ? String(localized: "Flipping image…") : String(localized: "Rotating image…")
        case .resizeImages: String(localized: "Resizing and optimizing images…")
        case .applyPreset: String(localized: "Applying conversion preset…")
        case .transcribeSpeech: String(localized: "Transcribing speech on-device…")
        case .generateSubtitlesSRT: String(localized: "Generating SRT subtitles…")
        case .combineImagesToPDF: String(localized: "Building PDF document…")
        case .renderPDFToImages: String(localized: "Rendering PDF pages as images…")
        case .mergePDFs: String(localized: "Merging PDF documents…")
        case .extractPDFText: String(localized: "Extracting text from PDF…")
        case .compressPDF: String(localized: "Compressing PDF document…")
        case .createImageCollage: String(localized: "Composing photo collage…")
        case .watermarkImages: String(localized: "Applying watermark to images…")
        case .createSlideshowVideo: String(localized: "Rendering 1080p photo slideshow video…")
        case .mergeAudioClips: String(localized: "Merging audio clips…")
        case .trimAudio: String(localized: "Trimming audio clip…")
        case .rotateVideo: String(localized: "Rotating video…")
        case let .extractPDFPages(_, _, split): split ? String(localized: "Splitting PDF pages…") : String(localized: "Extracting PDF pages…")
        case .createZIPArchive: String(localized: "Creating ZIP archive…")
        case .padImagesToAspectRatio: String(localized: "Fitting images to canvas…")
        case .adjustAudioVolume: String(localized: "Adjusting audio volume & fades…")
        case .blurFacesInImages: String(localized: "Detecting and blurring faces with Vision…")
        case .scanBarcodes: String(localized: "Scanning QR & barcodes with Vision…")
        case .generateQRCode: String(localized: "Generating high-res QR code…")
        case .createVideoStoryboard: String(localized: "Building video storyboard grid…")
        case .captureVideoFrameAt: String(localized: "Capturing video frame…")
        case .modifyPDFPages: String(localized: "Updating PDF pages…")
        case .readTextDocument: String(localized: "Reading attached text document…")
        case .extractColorPalette: String(localized: "Extracting dominant color palette…")
        case .reframeVideo: String(localized: "Reframing video aspect ratio on GPU…")
        case .watermarkPDF: String(localized: "Stamping watermark across PDF pages…")
        case .createWaveformVideo: String(localized: "Rendering audio waveform video…")
        case .mixBackgroundMusic: String(localized: "Mixing background music with video audio…")
        case .replaceImageBackgroundColor: String(localized: "Replacing background with solid color…")
        case .rotatePDFPages: String(localized: "Rotating PDF pages…")
        case .createSideBySideComparison: String(localized: "Creating side-by-side comparison…")
        case .createGradientPoster: String(localized: "Rendering gradient poster card…")
        case .loopVideo: String(localized: "Looping video clip…")
        case .classifyImages: String(localized: "Analyzing image scene with Vision…")
        case .createAppIconSet: String(localized: "Generating App Icon & Favicon set…")
        case .addVideoTextOverlay: String(localized: "Rendering video text overlay on GPU…")
        case .stitchImagesVertically: String(localized: "Stitching images vertically…")
        case .encryptPDF: String(localized: "Encrypting PDF with password…")
        case .createRingtoneM4R: String(localized: "Creating iPhone ringtone (.m4r)…")
        case .createScreenshotMockup: String(localized: "Framing screenshot mockup…")
        case .batchRenameFiles: String(localized: "Renaming files cleanly…")
        case .decryptPDF: String(localized: "Unlocking password-protected PDF…")
        case .splitVideoIntoEqualClips: String(localized: "Splitting video into equal clips…")
        case .createImageContactSheetPDF: String(localized: "Building photo contact-sheet PDF…")
        case .synthesizeSpeechAudio: String(localized: "Synthesizing spoken voiceover audio…")
        case .computeFileChecksums: String(localized: "Computing SHA-256 checksums…")
        case .inspectPhotoEXIF: String(localized: "Inspecting photo EXIF & GPS metadata…")
        case .createPrivacySafeImages: String(localized: "Applying Privacy Shield (faces, text, GPS/EXIF)…")
        case .proAutoEnhanceImages: String(localized: "Auto-leveling horizon and enhancing color & clarity…")
        case .enhanceVoiceClarity: String(localized: "Enhancing spoken voice clarity on-device…")
        case .trimImageMargins: String(localized: "Auto-trimming outer image margins…")
        case .analyzePhotoQuality: String(localized: "Scoring photo aesthetics and composition with Vision…")
        case .separateImageSubjects: String(localized: "Separating foreground subjects with Vision…")
        case .analyzeAudioSpectrum: String(localized: "Analyzing audio loudness & spectrum with Accelerate…")
        case .convertDocumentToMarkdown: String(localized: "Parsing document layout & tables with Vision…")
        case let .translateFileWithAppleTranslation(_, bilingual):
            bilingual
                ? String(localized: "Creating bilingual subtitles with Apple Translation…")
                : String(localized: "Translating on-device with Apple Translation…")
        case .generateImagePlaygroundArt: String(localized: "Creating artwork with Image Playground…")
        case .tagContentWithAppleIntelligence: String(localized: "Extracting semantic topics & tags with Apple Intelligence…")
        case .extractStructuredDocumentJSON: String(localized: "Extracting structured JSON with Vision & Apple Intelligence…")
        case .generateMediaChaptersAndBrief: String(localized: "Generating timestamped chapters with Apple Intelligence…")
        case .applyStudioPortraitBackdrop: String(localized: "Compositing studio lighting backdrop with Vision…")
        case .compareDocumentsWithAI: String(localized: "Comparing documents with Vision & Apple Intelligence…")
        case .applySelectiveColorPop: String(localized: "Applying selective color pop with Vision…")
        case .auditDocumentRisksAndActions: String(localized: "Auditing document risks and obligations with Apple Intelligence…")
        case .generateSocialCropPack: String(localized: "Framing social crop pack with Vision Saliency…")
        case .draftShareMessage: String(localized: "Drafting ready-to-send message with Apple Intelligence…")
        case .enhanceCleanDocumentScan: String(localized: "Rectifying and enhancing document scan with Vision…")
        case .extractCalendarEventFromContent: String(localized: "Extracting calendar event with Apple Intelligence…")
        case .generateSmartVideoThumbnailPack: String(localized: "Scoring sharpest video hero frames with Vision AI…")
        case .generateInteractiveStudySheetHTML: String(localized: "Building interactive flashcards & quiz with Apple Intelligence…")
        case .applyCinematicDepthFocus: String(localized: "Rendering optical depth bokeh with Vision AI…")
        case .generateDepthCoverPoster: String(localized: "Composing depth-layered magazine cover with Vision AI…")
        case .generateInteractiveBriefingHTML: String(localized: "Building interactive executive briefing webpage with Apple Intelligence…")
        case .generateProductStudioPackshot: String(localized: "Rendering product studio packshot with Vision AI…")
        case .extractExpenseLedgerCSV: String(localized: "Extracting receipts & invoices into expense ledger CSV…")
        case .createAudiogramQuoteVideo: String(localized: "Rendering animated audiogram quote video with Apple Intelligence…")
        case .generateInteractiveDataDashboardHTML: String(localized: "Building interactive Liquid Glass data dashboard…")
        case .generateTravelPhotoJournalHTML: String(localized: "Mapping GPS & EXIF moments into an interactive travel photo journal…")
        case .generateBrandColorSystemHTML: String(localized: "Extracting WCAG brand color system & design tokens…")
        case .generateInteractivePodcastShowNotesHTML: String(localized: "Building interactive podcast show notes & searchable transcript…")
        case .generateInteractiveVideoStoryboardHTML: String(localized: "Detecting video scenes with Vision & building interactive storyboard…")
        case .generateUIDesignAuditHTML: String(localized: "Auditing UI hierarchy & WCAG contrast tokens with Vision…")
        case .extractSoundEventHighlightClip: String(localized: "Analyzing sound events with SoundAnalysis & extracting highlight clip…")
        case .generateSpatialParallaxCardHTML: String(localized: "Separating foreground subject & crafting 3D spatial parallax card…")
        case .generateInteractiveKnowledgeGraphHTML: String(localized: "Mapping entities & relationships into an interactive knowledge graph…")
        case .generateSpokenAudioBriefing: String(localized: "Writing briefing script & synthesizing spoken audio (.m4a)…")
        case .generateSpatial3DUSDZ: String(localized: "Sculpting 3D AR spatial diorama (.usdz) with Vision & SceneKit…")
        case .generateTwoHostAIPodcast: String(localized: "Scripting & recording two-host AI podcast dialogue (.m4a)…")
        case .generateGeospatialRouteGPX: String(localized: "Extracting GPS coordinates & plotting Apple Maps route (.gpx)…")
        case .generateCodeArchitectureBlueprintHTML: String(localized: "Mapping code symbols & building interactive architecture blueprint…")
        case .vectorizeImageToSVG: String(localized: "Tracing Vision contours & fitting smooth SVG Bézier curves…")
        case .publishEBookEPUB: String(localized: "Designing editorial cover & packaging Apple Books eBook (.epub)…")
        case .extractCinematicLUT: String(localized: "Analyzing color zones & synthesizing 17×17×17 3D LUT (.cube)…")
        case .applyColorLUT: String(localized: "Applying 3D color LUT via Metal CoreImage…")
        case .createBeatSyncedVisualizerVideo: String(localized: "Computing 32-band Accelerate FFT spectrum & rendering beat visualizer…")
        case .generateInteractiveKanbanHTML: String(localized: "Structuring action items & decisions into an interactive Kanban board…")
        case .transcribeAudioToMIDI: String(localized: "Analyzing harmonic pitch & chords via Accelerate FFT into MIDI (.mid)…")
        case .renderMIDIToAudio: String(localized: "Synthesizing stereo studio piano audio (.m4a) from MIDI score…")
        case .separateAudioStems: String(localized: "Separating vocal & instrumental stems via Accelerate STFT…")
        case .renderSpatial3DAudio: String(localized: "Rendering 3D HRTF binaural spatial audio via AVAudioEnvironmentNode…")
        case .createDepthParallaxVideo: String(localized: "Lifting Vision depth layers & rendering 2.5D motion video (.mp4)…")
        case .generateFontSpecimenStudio: String(localized: "Inspecting CoreText metrics & building interactive Type Specimen…")
        case .synthesizeMultiDocumentResearchMatrix: String(localized: "Cross-referencing documents with NLEmbedding & FoundationModels…")
        case .generateHapticPatternAHAP: String(localized: "Analyzing spectral flux & bass transients into CoreHaptics (.ahap)…")
        case .createDynamicAppearanceWallpaperHEIC: String(localized: "Synthesizing & packaging dynamic Light/Dark HEIC wallpaper…")
        case .analyzeBodyPoseBiomechanics: String(localized: "Detecting 19-joint Vision body pose & rendering angle HUD…")
        case .createSyncedLyricVideo: String(localized: "Rendering Liquid Glass synced lyric video (.mp4)…")
        case .convertToLRCLyrics: String(localized: "Formatting timestamped synced lyrics (.lrc)…")
        case .masterOrStyleAudio: String(localized: "Running offline AVAudioEngine EQ, reverb & true-peak limiter…")
        case .exportSQLiteStudioReport: String(localized: "Inspecting SQLite3 schema & exporting structured rows…")
        case .extractColorSwatchASE: String(localized: "Clustering colors & encoding binary Adobe Swatch (.ase)…")
        case .developCameraRAW: String(localized: "Developing Camera RAW sensor data through CIRAWFilter Metal pipeline…")
        case .createWalletPassPKPass: String(localized: "Assembling Apple Wallet pass (.pkpass) & SHA-1 manifest…")
        case .generateMusicXMLScore: String(localized: "Engraving quantized MusicXML 4.0 digital sheet score…")
        case .generateAnkiFlashcardDeck: String(localized: "Synthesizing spaced-repetition cards & compiling Anki (.apkg)…")
        case .createComputationalLongExposure: String(localized: "Aligning frames via Vision & stacking through Accelerate vDSP…")
        case .generateUnifiedDiffPatch: String(localized: "Computing POSIX unified diff hunks (.diff)…")
        case .convertOrAuditPlistOrCatalog: String(localized: "Inspecting Apple Property List / String Catalog structure…")
        case .createOrConvertExcelXLSX: String(localized: "Compiling styled OpenXML Excel workbook (.xlsx)…")
        case .createOrConvertWordDOCX: String(localized: "Building styled OpenXML Word document (.docx)…")
        case .encryptOrDecryptVault: String(localized: "Deriving PBKDF2-SHA256 key & running AES-256-GCM vault cipher…")
        case .applyOrInspectInvisibleImageSeal: String(localized: "Embedding / verifying SHA-256 invisible image provenance seal…")
        case .inspectOrConvertCertificate: String(localized: "Auditing X.509 SSL/TLS certificate via Apple Security…")
        case .processOrCreateJupyterNotebook: String(localized: "Processing Jupyter Notebook (.ipynb) cells & outputs…")
        case .processEmailEML: String(localized: "Decoding RFC 5322 MIME email & auth headers…")
        case .analyzeAudioSpectrogram: String(localized: "Running Accelerate vDSP FFT forensic spectrogram…")
        case .createOrInspectComicCBZ: String(localized: "Assembling .cbz comic / manga archive & ComicInfo.xml…")
        case .createOrInspectMermaidDiagram: String(localized: "Synthesizing offline interactive Mermaid diagram (.mmd)…")
        case .convertStructuredConfig: String(localized: "Transcoding YAML / TOML / JSON structured configuration…")
        case .createOrConvertPresentationPPTX: String(localized: "Compiling 16:9 OpenXML PowerPoint deck (.pptx)…")
        case .generateOrConvertChordPro: String(localized: "Analyzing chords & building playable ChordPro sheet (.cho)…")
        case .createOrConvertMindMapOPML: String(localized: "Synthesizing hierarchical OPML 2.0 mind map (.opml)…")
        case .extractOrConvertBibliography: String(localized: "Extracting & formatting academic references (.bib / .ris)…")
        case .auditOrSanitizeHARTrace: String(localized: "Auditing & sanitizing HTTP Archive network trace (.har)…")
        case .inspectOrConvertICCProfile: String(localized: "Inspecting ICC color profile & CIE 1931 gamut…")
        case .generateOrConvertLaTeX: String(localized: "Compiling scientific LaTeX document (.tex)…")
        case .buildOrParseRSSFeed: String(localized: "Building / parsing RSS 2.0 & Atom feed…")
        case .sculptImageTo3DSTL: String(localized: "Sculpting watertight 3D-printable STL relief mesh…")
        case .smartAutoRenameFiles: String(localized: "Analyzing content & dates for smart file rename…")
        case .addPDFPageNumbers: String(localized: "Adding page numbers to PDF…")
        case .generateDataChart: String(localized: "Rendering data chart PNG…")
        case .createCircularAvatar: String(localized: "Creating circular avatar PNG…")
        case .convertStructuredData: String(localized: "Converting structured data…")
        case .analyzeStructuredData: String(localized: "Analyzing dataset statistics…")
        case .replaceTextInDocument: String(localized: "Replacing text across document…")
        case .shiftSubtitleTiming: String(localized: "Shifting subtitle timestamps…")
        case .createPolaroidFrame: String(localized: "Framing Polaroid print card…")
        case .convertImageToBase64DataURI: String(localized: "Encoding image as Base64 Data URI…")
        case .changeAudioSpeed: String(localized: "Adjusting audio playback speed…")
        case .applyImageRoundedCorners: String(localized: "Rounding image corners…")
        case let .applyVideoFilter(style): String(localized: "Applying \(style.displayLabel) filter to video on GPU…")
        case .createAnimatedGIFFromImages: String(localized: "Building animated GIF from images…")
        case .createSplitScreenVideo: String(localized: "Composing split-screen comparison video…")
        case .createPictureInPictureVideo: String(localized: "Composing Picture-in-Picture video…")
        case .renderAudioWaveformPNG: String(localized: "Rendering audio waveform PNG…")
        case .extractZIPArchive: String(localized: "Extracting ZIP archive…")
        case .addVideoFadeInOut: String(localized: "Applying cinematic video & audio fades…")
        case .createIntroTitleVideo: String(localized: "Rendering typography intro title video…")
        case .mergeTextDocuments: String(localized: "Merging text documents…")
        case .splitImageIntoGrid: String(localized: "Splitting image into grid tiles…")
        case .stripSubtitleTimestamps: String(localized: "Stripping subtitle timestamps…")
        case .scanDocumentPerspective: String(localized: "Scanning and straightening document with Vision…")
        case .stitchImagesHorizontally: String(localized: "Stitching images horizontally…")
        case .generateBarcode: String(localized: "Generating high-res barcode…")
        case .cropVideoToAspectRatio: String(localized: "Cropping video to aspect ratio on GPU…")
        case .normalizeAudioLoudness: String(localized: "Normalizing audio loudness…")
        case .redactSensitiveText: String(localized: "Redacting sensitive text with Vision…")
        case .flipVideoHorizontally: String(localized: "Flipping video horizontally on GPU…")
        case .trimAudioSilence: String(localized: "Detecting and trimming audio silence…")
        case .adjustImageColor: String(localized: "Adjusting image color and exposure…")
        case .createBoomerangVideo: String(localized: "Rendering Boomerang loop video…")
        case .createDieCutStickers: String(localized: "Creating die-cut white-bordered stickers…")
        case .crossfadeAudioClips: String(localized: "Crossfading and merging audio clips…")
        case .createDarkModePDF: String(localized: "Converting PDF to Dark Mode…")
        case .watermarkImagesTiled: String(localized: "Applying full-canvas proof watermark…")
        case .createCalendarICS: String(localized: "Generating Apple Calendar (.ics) invite…")
        case .createContactVCard: String(localized: "Creating Apple Contacts (.vcf) card…")
        case .createPDFTwoUpHandout: String(localized: "Building 2-up handout PDF…")
        case .createTitleThumbnail: String(localized: "Designing cover thumbnail…")
        case .createWiFiQRCodeCard: String(localized: "Generating Wi-Fi QR card…")
        case .createImageBorderFrame: String(localized: "Adding gallery border frame…")
        case .overlayLogoOnVideo: String(localized: "Compositing logo watermark on video…")
        case .createPassportIDPhotoSheet: String(localized: "Building 4×6 6-up ID photo sheet…")
        case .stripPDFMetadata: String(localized: "Scrubbing hidden PDF metadata…")
        case .createPresentationSlidesPDF: String(localized: "Rendering 16:9 presentation slide deck PDF…")
        case .extractSignaturePNG: String(localized: "Extracting transparent signature PNG…")
        case .generatePieChart: String(localized: "Rendering donut/pie chart PNG…")
        case .inspectZIPContents: String(localized: "Inspecting ZIP archive contents…")
        case .signPDFWithImage: String(localized: "Stamping signature onto PDF…")
        case .generateLineChart: String(localized: "Rendering trend line chart PNG…")
        case .addPDFHeaderFooter: String(localized: "Adding header & footer to PDF…")
        case .burnSubtitlesOnVideo: String(localized: "Burning synchronized subtitles onto video on GPU…")
        case .createInvoicePDF: String(localized: "Generating vector invoice/quote PDF…")
        case .compareTextDocuments: String(localized: "Comparing text files line-by-line…")
        case .reverseVideo: String(localized: "Reversing video playback…")
        case .createColoringPageLineArt: String(localized: "Converting photo to sketch line art…")
        case .createChecklistPDF: String(localized: "Generating printable checklist PDF…")
        case .loopAudio: String(localized: "Looping audio track seamlessly…")
        case .blurImageBackground: String(localized: "Blurring photo background with Vision depth cutout…")
        case .createFlashcardsPDF: String(localized: "Generating printable study flashcards PDF…")
        case .extractVideoHighlightClip: String(localized: "Scoring video frames for AI highlight clip…")
        case .createResumeProfilePDF: String(localized: "Generating vector profile/resume PDF…")
        case .overlayLogoOnImages: String(localized: "Stamping PNG logo watermark onto photo(s)…")
        case .createSocialCarouselPNGs: String(localized: "Designing 4:5 social carousel slides…")
        case .splitAudioIntoEqualClips: String(localized: "Splitting audio into equal clips…")
        case .createVisualBusinessCardPNG: String(localized: "Designing visual QR business card PNG…")
        case .createCertificateAwardPDF: String(localized: "Generating printable vector certificate PDF…")
        case .applyImageDuotone: String(localized: "Applying editorial duotone color grade…")
        case .createMultiQRLinkCard: String(localized: "Designing multi-QR link card PNG…")
        case .createTimelineInfographic: String(localized: "Rendering visual timeline roadmap PNG…")
        case .applyImagePixelArt: String(localized: "Converting photo into retro pixel art…")
        case .prependPDFCoverPage: String(localized: "Prepending styled cover page to PDF…")
        case .createComparisonMatrix: String(localized: "Rendering visual comparison matrix PNG…")
        case .createNotesTemplatePDF: String(localized: "Generating printable vector notes template PDF…")
        case .applyImageVintageFilm: String(localized: "Applying 35mm vintage film color grade & grain…")
        case .createWeeklyPlannerPDF: String(localized: "Generating printable weekly planner PDF…")
        case .createQuoteCardPNG: String(localized: "Designing editorial social quote card PNG…")
        case .applyImageComicArt: String(localized: "Converting photo into pop-art comic illustration…")
        case .createMindMapDiagram: String(localized: "Rendering radial mind map diagram PNG…")
        case .inspectPDFStructure: String(localized: "Inspecting PDF table of contents & structure…")
        case .applyImageTiltShift: String(localized: "Applying tilt-shift miniature depth-of-field…")
        case .pickBestPhotos: String(localized: "Ranking best photos with Vision Aesthetics…")
        case .straightenHorizon: String(localized: "Detecting & straightening horizon with Vision…")
        case .highlightPDFKeywords: String(localized: "Highlighting keywords across PDF pages…")
        case .classifyAudioSounds: String(localized: "Classifying sound events with SoundAnalysis…")
        case .findSimilarPhotos: String(localized: "Clustering similar photos with Vision FeaturePrint…")
        case .detectVideoScenes: String(localized: "Detecting video scene transitions with Vision…")
        case .extractTableToCSV: String(localized: "Extracting structured table into CSV with Vision OCR…")
        case .makeSearchablePDF: String(localized: "Embedding searchable Vision OCR text layer…")
        case .upscaleImages: String(localized: "Upscaling & denoising images on GPU…")
        case .removeVideoSilence: String(localized: "Detecting & cutting silent video pauses…")
        case .stripMetadata: String(localized: "Removing GPS & EXIF metadata…")
        case .compressVideoToTargetSize: String(localized: "Compressing video to target size…")
        case .createGIF: String(localized: "Creating animated GIF…")
        case .remuxVideo: String(localized: "Remuxing video container…")
        case .extractAudio: String(localized: "Extracting audio track…")
        case .compareFiles: String(localized: "Comparing media files…")
        case .checkCompatibility: String(localized: "Checking format compatibility…")
        case .extractAnimatedImageFrames: String(localized: "Extracting animated image frames…")
        case .redactSensitiveDocument: String(localized: "Redacting sensitive personal info…")
        case .analyzeDocumentTextMetrics: String(localized: "Analyzing document text metrics with NaturalLanguage…")
        case .stampPhotoDateOverlay: String(localized: "Stamping retro film capture date…")
        case .analyzeDocumentSentiment: String(localized: "Analyzing document sentiment & tone…")
        case .inspectBatch: String(localized: "Inspecting media files…")
        case .convertMixedBatch: String(localized: "Converting mixed media batch…")
        case .runCustomFFmpeg: String(localized: "Running custom FFmpeg pipeline…")
        case .smartConvert: String(localized: "Running smart conversion…")
        }
    }

    nonisolated var shortLabel: String {
        let trimmed = progressLabel.trimmingCharacters(in: CharacterSet(charactersIn: "…. "))
        return trimmed.isEmpty ? progressLabel : trimmed
    }

    nonisolated var stepSymbol: String {
        switch self {
        case .removeBackground, .replaceImageBackgroundColor:
            "person.and.background.dotted"
        case .extractTextOCR, .extractTableToCSV:
            "text.viewfinder"
        case .pickBestThumbnail, .extractMultipleFrames, .captureVideoFrameAt, .createVideoStoryboard:
            "photo.badge.checkmark"
        case .smartCrop, .cropVideoToAspectRatio:
            "crop"
        case .trimVideo, .trimAudio, .trimAudioSilence, .removeVideoSilence, .splitVideoIntoEqualClips, .splitAudioIntoEqualClips:
            "scissors"
        case .changeVideoSpeed, .changeAudioSpeed:
            "forward.fill"
        case .mergeVideoClips, .muxVideoAndAudio, .detectVideoScenes:
            "film.stack"
        case .muteVideo:
            "speaker.slash.fill"
        case .applyImageFilter, .applyVideoFilter, .applyImageVintageFilm:
            "camera.filters"
        case .rotateOrFlipImages, .rotateVideo, .rotatePDFPages, .flipVideoHorizontally:
            "rotate.right"
        case .resizeImages, .padImagesToAspectRatio, .reframeVideo, .upscaleImages:
            "aspectratio"
        case .transcribeSpeech, .classifyAudioSounds:
            "waveform.badge.mic"
        case .generateSubtitlesSRT, .shiftSubtitleTiming, .burnSubtitlesOnVideo:
            "captions.bubble"
        case .combineImagesToPDF, .mergePDFs, .extractPDFText, .compressPDF, .extractPDFPages,
             .modifyPDFPages, .watermarkPDF, .encryptPDF, .decryptPDF, .addPDFPageNumbers,
             .createDarkModePDF, .createPDFTwoUpHandout, .stripPDFMetadata, .addPDFHeaderFooter,
             .prependPDFCoverPage, .inspectPDFStructure, .highlightPDFKeywords, .makeSearchablePDF:
            "doc.richtext"
        case .renderPDFToImages, .createImageCollage, .createImageContactSheetPDF, .splitImageIntoGrid:
            "rectangle.grid.2x2"
        case .createSlideshowVideo, .createGIF, .createAnimatedGIFFromImages, .createIntroTitleVideo,
             .extractVideoHighlightClip:
            "sparkles.tv"
        case .mergeAudioClips, .extractAudio, .adjustAudioVolume, .createWaveformVideo,
             .renderAudioWaveformPNG, .normalizeAudioLoudness, .crossfadeAudioClips, .synthesizeSpeechAudio:
            "waveform"
        case .createZIPArchive, .extractZIPArchive, .inspectZIPContents:
            "doc.zipper"
        case .blurFacesInImages, .redactSensitiveText, .stripMetadata:
            "hand.raised.shield"
        case .createPrivacySafeImages, .redactSensitiveDocument:
            "hand.raised.shield.fill"
        case .proAutoEnhanceImages:
            "wand.and.stars"
        case .enhanceVoiceClarity:
            "waveform.badge.mic"
        case .trimImageMargins:
            "crop"
        case .analyzePhotoQuality:
            "sparkles.rectangle.stack"
        case .separateImageSubjects:
            "square.on.square.dashed"
        case .analyzeAudioSpectrum:
            "waveform.path.ecg"
        case .convertDocumentToMarkdown:
            "doc.richtext"
        case .translateFileWithAppleTranslation:
            "translate"
        case .generateImagePlaygroundArt:
            "wand.and.stars"
        case .tagContentWithAppleIntelligence:
            "tag.fill"
        case .extractStructuredDocumentJSON:
            "curlybraces.square.fill"
        case .generateMediaChaptersAndBrief:
            "list.bullet.rectangle.portrait.fill"
        case .applyStudioPortraitBackdrop:
            "light.max"
        case .compareDocumentsWithAI:
            "doc.on.doc.fill"
        case .applySelectiveColorPop:
            "camera.filters"
        case .auditDocumentRisksAndActions:
            "checklist.checked"
        case .generateSocialCropPack:
            "aspectratio"
        case .draftShareMessage:
            "envelope.badge.fill"
        case .enhanceCleanDocumentScan:
            "doc.viewfinder.fill"
        case .extractCalendarEventFromContent:
            "calendar.badge.plus"
        case .generateSmartVideoThumbnailPack:
            "photo.stack.fill"
        case .generateInteractiveStudySheetHTML:
            "graduationcap.fill"
        case .applyCinematicDepthFocus:
            "camera.aperture"
        case .generateDepthCoverPoster:
            "magazine.fill"
        case .generateInteractiveBriefingHTML:
            "safari.fill"
        case .generateProductStudioPackshot:
            "shippingbox.fill"
        case .extractExpenseLedgerCSV:
            "tablecells.fill"
        case .createAudiogramQuoteVideo:
            "waveform.and.magnifyingglass"
        case .generateInteractiveDataDashboardHTML:
            "chart.bar.xaxis"
        case .generateTravelPhotoJournalHTML:
            "map.fill"
        case .generateBrandColorSystemHTML:
            "paintpalette.fill"
        case .generateInteractivePodcastShowNotesHTML:
            "mic.badge.waveform.fill"
        case .generateInteractiveVideoStoryboardHTML:
            "film.stack.fill"
        case .generateUIDesignAuditHTML:
            "paintbrush.pointed.fill"
        case .extractSoundEventHighlightClip:
            "waveform.badge.magnifyingglass"
        case .generateSpatialParallaxCardHTML:
            "cube.transparent.fill"
        case .generateInteractiveKnowledgeGraphHTML:
            "point.3.connected.trianglepath.dotted"
        case .generateSpokenAudioBriefing:
            "headphones.circle.fill"
        case .generateSpatial3DUSDZ:
            "arkit"
        case .generateTwoHostAIPodcast:
            "person.2.wave.2.fill"
        case .generateGeospatialRouteGPX:
            "map.fill"
        case .generateCodeArchitectureBlueprintHTML:
            "cpu.fill"
        case .vectorizeImageToSVG:
            "scribble.variable"
        case .publishEBookEPUB:
            "book.closed.fill"
        case .extractCinematicLUT:
            "cube.fill"
        case .applyColorLUT:
            "camera.filters"
        case .createBeatSyncedVisualizerVideo:
            "waveform.circle.fill"
        case .generateInteractiveKanbanHTML:
            "rectangle.split.3x1.fill"
        case .transcribeAudioToMIDI:
            "pianokeys.inverse"
        case .renderMIDIToAudio:
            "music.note"
        case .separateAudioStems:
            "slider.vertical.3"
        case .renderSpatial3DAudio:
            "airpodsmax"
        case .createDepthParallaxVideo:
            "cube.transparent.fill"
        case .generateFontSpecimenStudio:
            "textformat"
        case .synthesizeMultiDocumentResearchMatrix:
            "doc.text.magnifyingglass"
        case .generateHapticPatternAHAP:
            "iphone.radiowaves.left.and.right"
        case .createDynamicAppearanceWallpaperHEIC:
            "sun.horizon.fill"
        case .analyzeBodyPoseBiomechanics:
            "figure.walk.motion"
        case .createSyncedLyricVideo:
            "quote.bubble.fill"
        case .convertToLRCLyrics:
            "music.note.list"
        case .masterOrStyleAudio:
            "dial.high.fill"
        case .exportSQLiteStudioReport:
            "cylinder.split.1x2.fill"
        case .extractColorSwatchASE:
            "swatchpalette.fill"
        case .developCameraRAW:
            "camera.filters"
        case .createWalletPassPKPass:
            "wallet.pass.fill"
        case .generateMusicXMLScore:
            "music.quarternote.3"
        case .generateAnkiFlashcardDeck:
            "rectangle.stack.fill.badge.plus"
        case .createComputationalLongExposure:
            "camera.shutter.button.fill"
        case .generateUnifiedDiffPatch:
            "arrow.left.arrow.right.square.fill"
        case .convertOrAuditPlistOrCatalog:
            "list.bullet.rectangle.fill"
        case .createOrConvertExcelXLSX:
            "tablecells.fill"
        case .createOrConvertWordDOCX:
            "doc.text.fill"
        case .encryptOrDecryptVault:
            "lock.shield.fill"
        case .applyOrInspectInvisibleImageSeal:
            "checkmark.seal.fill"
        case .inspectOrConvertCertificate:
            "checkerboard.shield"
        case .processOrCreateJupyterNotebook:
            "book.pages.fill"
        case .processEmailEML:
            "envelope.open.fill"
        case .analyzeAudioSpectrogram:
            "waveform.path.ecg.rectangle.fill"
        case .createOrInspectComicCBZ:
            "books.vertical.fill"
        case .createOrInspectMermaidDiagram:
            "point.3.connected.trianglepath.dotted"
        case .convertStructuredConfig:
            "curlybraces.square.fill"
        case .createOrConvertPresentationPPTX:
            "rectangle.on.rectangle.angled"
        case .generateOrConvertChordPro:
            "guitars.fill"
        case .createOrConvertMindMapOPML:
            "circle.hexagongrid.fill"
        case .extractOrConvertBibliography:
            "text.book.closed.fill"
        case .auditOrSanitizeHARTrace:
            "network"
        case .inspectOrConvertICCProfile:
            "scope"
        case .generateOrConvertLaTeX:
            "function"
        case .buildOrParseRSSFeed:
            "dot.radiowaves.up.forward"
        case .sculptImageTo3DSTL:
            "cube.transparent.fill"
        case .smartAutoRenameFiles:
            "text.badge.star"
        case .extractAnimatedImageFrames:
            "photo.stack.fill"
        case .analyzeDocumentTextMetrics:
            "text.magnifyingglass"
        case .stampPhotoDateOverlay:
            "calendar.badge.clock"
        case .analyzeDocumentSentiment:
            "face.smiling"
        case .scanBarcodes, .generateQRCode, .createMultiQRLinkCard:
            "qrcode"
        case .generateBarcode:
            "barcode"
        case .readTextDocument, .mergeTextDocuments, .stripSubtitleTimestamps, .replaceTextInDocument, .compareTextDocuments:
            "doc.plaintext"
        case .extractColorPalette, .applyImageDuotone:
            "paintpalette.fill"
        case .mixBackgroundMusic:
            "music.note.tv"
        case .loopVideo, .loopAudio, .createBoomerangVideo, .reverseVideo:
            "repeat"
        case .classifyImages, .pickBestPhotos, .findSimilarPhotos:
            "eye.fill"
        case .scanDocumentPerspective:
            "doc.viewfinder.fill"
        case .blurImageBackground, .applyImageTiltShift, .inspectPhotoEXIF:
            "camera.aperture"
        case .extractSignaturePNG, .signPDFWithImage:
            "signature"
        case .generateDataChart, .generatePieChart, .generateLineChart, .analyzeStructuredData:
            "chart.bar.fill"
        case .createCalendarICS, .createWeeklyPlannerPDF:
            "calendar"
        case .createContactVCard, .createVisualBusinessCardPNG:
            "person.crop.rectangle.fill"
        case .createPresentationSlidesPDF, .createFlashcardsPDF:
            "rectangle.on.rectangle.angled"
        case .createChecklistPDF:
            "checklist"
        case .createCertificateAwardPDF:
            "rosette"
        case .createMindMapDiagram:
            "point.3.connected.trianglepath.dotted"
        case .runCustomFFmpeg:
            "terminal.fill"
        default:
            "sparkles"
        }
    }
}

/// Lightweight deterministic fallback router used only when Apple Intelligence
/// (`FoundationModels`) is unavailable or the autonomous tool-calling session cannot run.
enum StudioNaturalLanguageRouter {
    /// Deterministic fallback for simple file-free creation prompts (QR code, barcode)
    /// when Apple Intelligence (`FoundationModels`) is unavailable on the device.
    nonisolated static func routeFileFreeFallback(prompt: String) -> StudioResolvedAction? {
        let lower = prompt.lowercased()
        let urlRegex = try? NSRegularExpression(pattern: #"https?://[^\s"']+"#, options: .caseInsensitive)
        let nsPrompt = prompt as NSString
        let detectedURL: String? = urlRegex?
            .firstMatch(in: prompt, range: NSRange(location: 0, length: nsPrompt.length))
            .map { nsPrompt.substring(with: $0.range) }

        if lower.contains("qr") || lower.contains("큐알") {
            let payload = detectedURL ?? extractQuotedText(in: prompt)
            if let payload, !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .generateQRCode(content: payload)
            }
        }
        if lower.contains("barcode") || lower.contains("바코드") {
            let payload = extractQuotedText(in: prompt) ?? detectedURL
            if let payload, !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .generateBarcode(content: payload, symbology: "code128")
            }
        }
        if lower.contains("anki") || lower.contains("apkg") || lower.contains("안키") || lower.contains("암기 덱") {
            return .generateAnkiFlashcardDeck(deckTitle: nil, cardCount: 12, promptTopic: prompt)
        }
        if lower.contains("pkpass") || lower.contains("wallet pass") || lower.contains("월렛 패스") {
            return .createWalletPassPKPass(styleHint: nil, titleHint: nil, promptContext: prompt)
        }
        if lower.contains(".xlsx") || (lower.contains("excel") && (lower.contains("workbook") || lower.contains("sheet") || lower.contains("table") || lower.contains("create"))) || lower.contains("엑셀") {
            return .createOrConvertExcelXLSX(targetFormat: "xlsx", titleHint: nil, promptTopic: prompt)
        }
        if lower.contains(".docx") || lower.contains("word doc") || lower.contains("워드 문서") {
            return .createOrConvertWordDOCX(targetFormat: "docx", titleHint: nil, promptTopic: prompt)
        }
        if lower.contains("mermaid") || lower.contains(".mmd") || lower.contains("flowchart") || lower.contains("sequence diagram") || lower.contains("머메이드") || lower.contains("플로우차트") || lower.contains("순서도") {
            let dType = lower.contains("seq") || lower.contains("시퀀스") ? "sequence" : (lower.contains("state") || lower.contains("상태") ? "state" : (lower.contains("lr") || lower.contains("horiz") || lower.contains("가로") ? "lr" : "flowchart"))
            return .createOrInspectMermaidDiagram(diagramType: dType, promptTopic: prompt)
        }
        if lower.contains(".pptx") || lower.contains("powerpoint") || lower.contains("파워포인트") || (lower.contains("프레젠테이션") && (lower.contains("만들") || lower.contains("pptx"))) || lower.contains("keynote deck") {
            let theme = lower.contains("light") || lower.contains("editorial") || lower.contains("라이트") ? "editorial" : (lower.contains("emerald") || lower.contains("green") ? "emerald" : (lower.contains("sunset") || lower.contains("warm") ? "sunset" : "midnight"))
            return .createOrConvertPresentationPPTX(targetFormat: "pptx", theme: theme, slideCount: 6, titleHint: nil, promptTopic: prompt)
        }
        if lower.contains("chordpro") || lower.contains(".cho") || lower.contains("lead sheet") || lower.contains("코드 악보") || lower.contains("기타 코드") {
            return .generateOrConvertChordPro(targetFormat: "cho", transposeSemitones: 0, titleHint: nil, promptTopic: prompt)
        }
        if lower.contains(".opml") || lower.contains("opml") || lower.contains("mindnode") || lower.contains("xmind") {
            return .createOrConvertMindMapOPML(targetFormat: "opml", titleHint: nil, promptTopic: prompt)
        }
        if lower.contains("latex") || lower.contains(".tex") || lower.contains("레이텍") {
            return .generateOrConvertLaTeX(targetFormat: "tex", titleHint: nil, promptTopic: prompt)
        }
        if lower.contains(".icc") || lower.contains("icc profile") || lower.contains("컬러 프로파일") {
            let pName = lower.contains("adobe") ? "adobeRGB" : (lower.contains("srgb") ? "srgb" : (lower.contains("2020") ? "rec2020" : (lower.contains("prophoto") || lower.contains("romm") ? "prophoto" : "displayP3")))
            return .inspectOrConvertICCProfile(mode: "extract", targetProfileName: pName)
        }
        if lower.contains(".rss") || lower.contains("rss feed") || lower.contains("podcast feed") || lower.contains("팟캐스트 피드") {
            return .buildOrParseRSSFeed(targetFormat: "rss", titleHint: nil, authorHint: nil, promptTopic: prompt)
        }
        if lower.contains("image playground") || lower.contains("이미지 플레이그라운드")
            || lower.contains("일러스트 그려") || lower.contains("그림 그려")
            || lower.contains("generate illustration") || lower.contains("generate artwork") {
            let style = (lower.contains("anim") || lower.contains("애니") || lower.contains("3d"))
                ? "animation"
                : ((lower.contains("sketch") || lower.contains("스케치")) ? "sketch" : "illustration")
            return .generateImagePlaygroundArt(concept: prompt, style: style)
        }
        return nil
    }

    nonisolated static func routePipeline(
        prompt: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool = false,
        hasZIPs: Bool = false
    ) -> [StudioResolvedAction] {
        let lower = prompt.lowercased()

        // Detect obvious 2-step chains
        if (lower.contains("배경") || lower.contains("background") || lower.contains("누끼")) && lower.contains("pdf") {
            return [.removeBackground(cropToSubject: false), .combineImagesToPDF(documentName: nil)]
        }
        if (lower.contains("mute") || lower.contains("음소거") || lower.contains("소리 제거"))
            && (lower.contains("mb") || lower.contains("compress") || lower.contains("압축")) {
            let mb = allDoubles(in: lower).first ?? 10.0
            return [.muteVideo, .compressVideoToTargetSize(targetMB: max(1.0, min(mb, 4096.0)))]
        }

        return [
            deterministicRouteSingle(
                prompt: prompt,
                fileCount: fileCount,
                hasVideos: hasVideos,
                hasImages: hasImages,
                hasAudio: hasAudio,
                hasPDFs: hasPDFs,
                hasZIPs: hasZIPs
            )
        ]
    }

    private nonisolated static func deterministicRouteSingle(
        prompt: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool
    ) -> StudioResolvedAction {
        let lower = prompt.lowercased()
        let langCode = detectLanguageCode(in: lower)

        // ZIP archive operations
        if hasZIPs {
            if lower.contains("list") || lower.contains("inspect") || lower.contains("목록") || lower.contains("안에") || lower.contains("뭐") || lower.contains("확인") {
                return .inspectZIPContents
            }
            if lower.contains("sha") || lower.contains("checksum") || lower.contains("해시") || lower.contains("체크섬") {
                return .computeFileChecksums
            }
            return .extractZIPArchive
        }

        // PDF document operations
        if hasPDFs {
            if lower.contains("pkpass") || lower.contains("wallet pass") || lower.contains("apple wallet") || lower.contains("월렛 패스") || lower.contains("탑승권") {
                return .createWalletPassPKPass(styleHint: nil, titleHint: nil, promptContext: prompt)
            }
            if lower.contains("anki") || lower.contains("apkg") || lower.contains("spaced repetition") || lower.contains("spaced-repetition") || lower.contains("안키") || lower.contains("암기 덱") {
                return .generateAnkiFlashcardDeck(deckTitle: nil, cardCount: 12, promptTopic: nil)
            }
            if fileCount >= 2 && (lower.contains("merge") || lower.contains("combine") || lower.contains("합쳐") || lower.contains("합치") || lower.contains("병합")) {
                return .mergePDFs
            }
            if lower.contains("searchable") || lower.contains("검색 가능") || (lower.contains("ocr") && lower.contains("pdf")) {
                return .makeSearchablePDF
            }
            if lower.contains("highlight") || lower.contains("형광펜") || lower.contains("하이라이트") {
                if let quoted = extractQuotedText(in: prompt), !quoted.isEmpty {
                    let terms = quoted.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    if !terms.isEmpty { return .highlightPDFKeywords(keywords: terms) }
                }
            }
            if lower.contains("dark") || lower.contains("다크") || lower.contains("야간") {
                return .createDarkModePDF
            }
            if lower.contains("watermark") || lower.contains("워터마크") {
                let extracted = extractQuotedText(in: prompt) ?? "CONFIDENTIAL"
                return .watermarkPDF(text: extracted)
            }
            if lower.contains("rotate") || lower.contains("회전") {
                let deg = lower.contains("180") ? 180 : ((lower.contains("270") || lower.contains("반시계") || lower.contains("left")) ? 270 : 90)
                return .rotatePDFPages(degrees: deg)
            }
            if lower.contains("split") || lower.contains("분할") || lower.contains("나눠") {
                return .extractPDFPages(startPage: nil, endPage: nil, splitIndividually: true)
            }
            if lower.contains("text") || lower.contains("텍스트") || lower.contains("글자") || lower.contains("ocr") || lower.contains("extract") {
                return .extractPDFText()
            }
            if lower.contains("compress") || lower.contains("shrink") || lower.contains("smaller") || lower.contains("압축") || lower.contains("용량") {
                return .compressPDF
            }
            if lower.contains("image") || lower.contains("png") || lower.contains("jpg") || lower.contains("jpeg") || lower.contains("이미지") || lower.contains("사진") {
                let fmt: ThumbnailImageFormatChoice = (lower.contains("jpg") || lower.contains("jpeg")) ? .jpeg : .png
                return .renderPDFToImages(format: fmt)
            }
        }

        // Smart upscale & denoise on images
        if hasImages && (lower.contains("upscale") || lower.contains("super resolution") || lower.contains("denoise") || lower.contains("업스케일") || lower.contains("화질 높") || lower.contains("고화질") || lower.contains("노이즈 제거")) {
            let factor = lower.contains("4x") || lower.contains("4배") ? 4.0 : 2.0
            return .upscaleImages(scaleFactor: factor, denoise: true)
        }

        // Auto jump-cut silence removal on video
        if hasVideos && (lower.contains("jump cut") || lower.contains("jump-cut") || lower.contains("dead air") || lower.contains("remove silence") || lower.contains("점프컷") || lower.contains("무음 구간") || lower.contains("무음 제거") || lower.contains("말 없는 구간")) {
            return .removeVideoSilence
        }

        // Face blur / privacy redaction on images
        if hasImages && (lower.contains("모자이크") || lower.contains("얼굴") || lower.contains("blur face") || lower.contains("mosaic")) {
            return .blurFacesInImages(mosaic: !lower.contains("blur"))
        }

        // Photo slideshow video (Images + optional Audio)
        if hasImages && !hasVideos && (lower.contains("slideshow") || lower.contains("슬라이드쇼") || lower.contains("into a video") || lower.contains("영상으로") || lower.contains("영상 만들")) {
            let secs = allDoubles(in: lower).first ?? 2.5
            return .createSlideshowVideo(secondsPerPhoto: max(0.5, min(secs, 15.0)))
        }

        // Photo collage
        if hasImages && fileCount >= 2 && (lower.contains("collage") || lower.contains("콜라주") || lower.contains("grid") || lower.contains("그리드")) {
            let fmt: ThumbnailImageFormatChoice = lower.contains("png") ? .png : .jpeg
            return .createImageCollage(format: fmt)
        }

        // Watermark images
        if hasImages && (lower.contains("watermark") || lower.contains("워터마크")) {
            let extracted = extractQuotedText(in: prompt) ?? "MyConverter Studio"
            return .watermarkImages(text: extracted)
        }

        // Rotate video
        if hasVideos && (lower.contains("rotate") || lower.contains("회전")) {
            let deg: Int
            if lower.contains("180") { deg = 180 }
            else if lower.contains("270") || lower.contains("left") || lower.contains("왼쪽") || lower.contains("반시계") { deg = 270 }
            else { deg = 90 }
            return .rotateVideo(degrees: deg)
        }

        // Audio-specific operations
        if hasAudio && !hasVideos {
            if lower.contains("ringtone") || lower.contains("벨소리") || lower.contains("m4r") {
                return .createRingtoneM4R(startSeconds: 0, durationSeconds: 30)
            }
            if lower.contains("loudness") || lower.contains("lufs") || lower.contains("spectrum") || lower.contains("true peak") || lower.contains("clipping") || lower.contains("라우드니스") || lower.contains("스펙트럼") || lower.contains("주파수") || lower.contains("음량 분석") || lower.contains("음량분석") {
                return .analyzeAudioSpectrum
            }
            if lower.contains("voice clarity") || lower.contains("enhance voice") || lower.contains("목소리") || lower.contains("음성 선명") || lower.contains("잡음 제거") {
                return .enhanceVoiceClarity
            }
            if lower.contains("normalize") || lower.contains("정규화") || lower.contains("볼륨 맞추") {
                return .normalizeAudioLoudness
            }
            if lower.contains("silence") || lower.contains("무음") || lower.contains("공백 제거") {
                return .trimAudioSilence
            }
            if fileCount >= 2 && (lower.contains("merge") || lower.contains("combine") || lower.contains("join") || lower.contains("합쳐") || lower.contains("합치") || lower.contains("병합")) {
                return .mergeAudioClips
            }
            if lower.contains("trim") || lower.contains("cut") || lower.contains("자르") || lower.contains("구간") {
                let nums = allDoubles(in: lower)
                if nums.count >= 2 {
                    return .trimAudio(startSeconds: nums[0], endSeconds: max(nums[0] + 0.5, nums[1]))
                }
                if nums.count == 1 {
                    return .trimAudio(startSeconds: 0, endSeconds: max(1.0, nums[0]))
                }
                return .trimAudio(startSeconds: 0, endSeconds: 15)
            }
        }

        // Video + Audio muxing
        if hasVideos && hasAudio && (
            lower.contains("replace") || lower.contains("put this audio") || lower.contains("add audio")
                || lower.contains("입혀") || lower.contains("합쳐") || lower.contains("배경음악") || lower.contains("mux")
        ) {
            return .muxVideoAndAudio
        }

        // Mute / remove audio from video
        if hasVideos && (
            lower.contains("mute") || lower.contains("remove audio") || lower.contains("no audio") || lower.contains("silent")
                || lower.contains("음소거") || lower.contains("소리 제거") || lower.contains("오디오 제거") || lower.contains("소리 없")
        ) {
            return .muteVideo
        }

        // Compare 2 files
        if fileCount >= 2 && (lower.contains("compare") || lower.contains("diff") || lower.contains("비교")) {
            return .compareFiles
        }

        // Animated image frame extraction
        if hasImages && !hasVideos && (lower.contains("frame") || lower.contains("프레임") || lower.contains("분해")) && (lower.contains("gif") || lower.contains("animated") || lower.contains("움짤") || lower.contains("애니메이션") || lower.contains("extract") || lower.contains("추출")) {
            return .extractAnimatedImageFrames(maxFrames: 12)
        }

        // Retro film date stamp on photos
        if hasImages && !hasVideos && (lower.contains("date stamp") || lower.contains("날짜 스탬프") || lower.contains("날짜 찍") || lower.contains("필름 날짜") || (lower.contains("날짜") && (lower.contains("스탬프") || lower.contains("필름") || lower.contains("넣어")))) {
            return .stampPhotoDateOverlay(customDateText: nil)
        }

        // Document sentiment & tone analysis
        if !hasVideos && !hasAudio && (lower.contains("sentiment") || lower.contains("감성") || lower.contains("감정 분석") || lower.contains("감정분석") || lower.contains("어조 분석") || lower.contains("톤 분석")) {
            return .analyzeDocumentSentiment
        }

        // Document text analytics (word count, reading time, entities, keywords)
        if !hasVideos && !hasAudio && (lower.contains("word count") || lower.contains("reading time") || lower.contains("text metrics") || lower.contains("글자수") || lower.contains("단어수") || lower.contains("읽기시간") || lower.contains("읽기 시간") || lower.contains("개체명") || lower.contains("문서분석") || lower.contains("문서 분석")) {
            return .analyzeDocumentTextMetrics
        }

        // Document sensitive data redaction
        if !hasImages && !hasVideos && !hasAudio && (lower.contains("redact") || lower.contains("anonymize") || lower.contains("pii") || lower.contains("마스킹") || lower.contains("익명화") || (lower.contains("개인정보") && (lower.contains("가려") || lower.contains("제거") || lower.contains("삭제")))) {
            return .redactSensitiveDocument
        }

        // Compatibility check
        if lower.contains("compatible") || lower.contains("compatibility") || lower.contains("호환") {
            let target = detectAnyFormatToken(in: lower) ?? "mp4"
            return .checkCompatibility(targetFormat: target)
        }

        // Background removal
        if lower.contains("배경") || lower.contains("누끼") || lower.contains("background") || lower.contains("cutout") {
            let crop = lower.contains("타이트") || lower.contains("자르") || lower.contains("crop") || lower.contains("sticker")
            return .removeBackground(cropToSubject: crop)
        }

        // Subtitles / Speech
        // Bilingual dual-language subtitles / On-device Apple Translation
        if lower.contains("bilingual") || lower.contains("이중 자막") || lower.contains("이중자막") || lower.contains("한영 자막") || lower.contains("듀얼 자막") || lower.contains("dual subtitle") {
            let targetLang = StudioModernAppleEngines.normalizedTargetLanguageCode(from: prompt)
            return .translateFileWithAppleTranslation(targetLanguage: targetLang, bilingualSubtitles: true)
        }
        if lower.contains("apple translation") || lower.contains("신경망 번역") || ((lower.contains("srt") || lower.contains("자막") || lower.contains("subtitle")) && (lower.contains("번역") || lower.contains("translat"))) {
            let targetLang = StudioModernAppleEngines.normalizedTargetLanguageCode(from: prompt)
            return .translateFileWithAppleTranslation(targetLanguage: targetLang, bilingualSubtitles: false)
        }

        // Vision Structured Document -> Markdown
        if (hasImages || hasPDFs) && (lower.contains("markdown") || lower.contains("마크다운"))
            && (lower.contains("구조") || lower.contains("문서") || lower.contains("스캔") || lower.contains("변환") || lower.contains("structure") || lower.contains("document") || lower.contains("convert") || lower.contains("table")) {
            return .convertDocumentToMarkdown
        }

        // Apple Intelligence Content Tagging
        if lower.contains("content tag") || lower.contains("자동 태그") || lower.contains("해시태그 추출") || lower.contains("키워드 태그") || lower.contains("주제 태그") || lower.contains("spotlight tag") || lower.contains("semantic tag") {
            return .tagContentWithAppleIntelligence
        }

        // Vision 26 + Apple Intelligence Structured Document -> JSON
        if !hasVideos && !hasAudio && (lower.contains("structured json") || lower.contains("구조화 json") || lower.contains("json으로 추출") || lower.contains("json 데이터 추출") || (lower.contains("json") && (lower.contains("영수증") || lower.contains("receipt") || lower.contains("invoice") || lower.contains("견적") || lower.contains("문서") || lower.contains("extract") || lower.contains("추출")))) {
            return .extractStructuredDocumentJSON
        }

        // Speech + Apple Intelligence Timestamped Chapters & Brief
        if (hasVideos || hasAudio || (!hasImages && !hasPDFs)) && (lower.contains("chapter") || lower.contains("챕터") || lower.contains("타임스탬프 요약") || lower.contains("구간 요약") || lower.contains("チャプター") || lower.contains("章节") || lower.contains("章節")) {
            return .generateMediaChaptersAndBrief
        }

        // Vision Instance Mask + CoreImage Studio Lighting Backdrop
        if hasImages && (lower.contains("studio backdrop") || lower.contains("studio lighting") || lower.contains("스튜디오 배경") || lower.contains("스튜디오 조명") || lower.contains("그라데이션 배경") || lower.contains("gradient backdrop") || lower.contains("スタジオ背景")) {
            let style: String = {
                if lower.contains("sunset") || lower.contains("warm") || lower.contains("선셋") || lower.contains("따뜻") { return "warmSunset" }
                if lower.contains("midnight") || lower.contains("dark") || lower.contains("다크") || lower.contains("미드나잇") { return "midnight" }
                if lower.contains("ocean") || lower.contains("blue") || lower.contains("오션") || lower.contains("블루") { return "oceanMist" }
                if lower.contains("white") || lower.contains("clean") || lower.contains("화이트") || lower.contains("흰") { return "cleanWhite" }
                return "studioGray"
            }()
            return .applyStudioPortraitBackdrop(style: style)
        }

        // Vision Instance Mask + CoreImage Selective Color Pop
        if hasImages && (lower.contains("color pop") || lower.contains("selective color") || lower.contains("monochrome background") || lower.contains("컬러 팝") || lower.contains("배경만 흑백") || lower.contains("배경 흑백") || lower.contains("피사체만 컬러") || lower.contains("モノクロ背景") || lower.contains("黑白背景")) {
            return .applySelectiveColorPop
        }

        // Vision 26 + Apple Intelligence Multi-Document Comparison
        if fileCount >= 2 && !hasVideos && !hasAudio && (lower.contains("compare these documents") || lower.contains("highlight key differences") || lower.contains("문서 비교") || lower.contains("차이점 비교") || lower.contains("pdf 비교") || (lower.contains("compare") && (hasPDFs || !hasImages))) {
            return .compareDocumentsWithAI
        }

        // Vision 26 + Apple Intelligence Document Risk Audit
        if !hasVideos && !hasAudio && (lower.contains("risk") || lower.contains("audit") || lower.contains("리스크") || lower.contains("위험 조항") || lower.contains("독소 조항") || lower.contains("계약서 검토") || lower.contains("リスク") || lower.contains("风险") || lower.contains("風險")) {
            return .auditDocumentRisksAndActions
        }

        // Vision Saliency Multi-Aspect Social Crop Pack (1:1, 4:5, 9:16, 16:9)
        if hasImages && (lower.contains("social crop") || lower.contains("crop pack") || lower.contains("4-aspect") || lower.contains("소셜 팩") || lower.contains("소셜 크롭") || lower.contains("비율별") || (lower.contains("1:1") && lower.contains("9:16"))) {
            return .generateSocialCropPack
        }

        // Vision Document Segmentation + CoreImage Clean Document Scan
        if hasImages && (lower.contains("clean scan") || lower.contains("document scan") || lower.contains("remove shadows") || lower.contains("그림자 제거") || lower.contains("문서 스캔") || lower.contains("스캔 보정") || lower.contains("흑백 스캔") || lower.contains("書類スキャン") || lower.contains("文档扫描")) {
            let mono = lower.contains("black & white") || lower.contains("black and white") || lower.contains("monochrome") || lower.contains("흑백") || lower.contains("白黒") || lower.contains("黑白")
            return .enhanceCleanDocumentScan(monochrome: mono)
        }

        // Vision 26 + FoundationModels Ready-to-Send Email / Share Draft
        if lower.contains("email summary") || lower.contains("share draft") || lower.contains("draft an email") || lower.contains("draft a ready-to-send") || lower.contains("이메일 초안") || lower.contains("메일 초안") || lower.contains("공유 메시지") || lower.contains("전달 메일") || lower.contains("メール下書き") || lower.contains("邮件草稿") || lower.contains("郵件草稿") {
            return .draftShareMessage(toneHint: nil)
        }

        // Vision 26 / Speech + FoundationModels Calendar Event (.ics) Extractor
        if lower.contains(".ics") || lower.contains("calendar event") || lower.contains("calendar invite") || lower.contains("apple calendar") || lower.contains("캘린더") || lower.contains("일정 추출") || lower.contains("일정으로") || lower.contains("カレンダー") || lower.contains("日历") || lower.contains("行事曆") {
            return .extractCalendarEventFromContent
        }

        // Vision + AVFoundation Smart Top-3 Video Thumbnail Pack
        if hasVideos && (lower.contains("top 3") || lower.contains("thumbnail pack") || lower.contains("hero thumbnail") || lower.contains("썸네일 팩") || lower.contains("썸네일 3") || lower.contains("대표 썸네일") || lower.contains("サムネイル3") || lower.contains("缩略图包")) {
            return .generateSmartVideoThumbnailPack(count: 3)
        }

        // Vision 26 / Speech + FoundationModels Interactive Study Guide & Quiz (.html)
        if lower.contains("interactive") && (lower.contains("study") || lower.contains("flashcard") || lower.contains("quiz")) || lower.contains("study guide") || lower.contains("인터랙티브") || lower.contains("학습 가이드") || lower.contains("퀴즈") || lower.contains("플래시카드") || lower.contains("クイズ") || lower.contains("测验") || lower.contains("測驗") {
            return .generateInteractiveStudySheetHTML
        }

        // Vision Foreground Instance Mask + CoreImage Cinematic Depth Bokeh
        if hasImages && (lower.contains("bokeh") || lower.contains("depth blur") || lower.contains("portrait depth") || lower.contains("보케") || lower.contains("아웃포커싱") || lower.contains("심도") || lower.contains("ボケ") || lower.contains("背景虚化") || lower.contains("景深")) {
            return .applyCinematicDepthFocus(blurRadius: 18.0)
        }

        // Vision Foreground Mask + CoreText + FoundationModels Depth-Layered Magazine Cover Poster
        if hasImages && (lower.contains("magazine cover") || lower.contains("depth-layered") || lower.contains("depth cover") || lower.contains("editorial cover") || lower.contains("매거진 커버") || lower.contains("잡지 표지") || lower.contains("깊이 포스터") || lower.contains("雑誌") || lower.contains("杂志封面") || lower.contains("雜誌封面")) {
            return .generateDepthCoverPoster(headline: nil, subtitle: nil)
        }

        // Vision 26 / Speech + FoundationModels Interactive Executive Briefing Micro-Site (.html)
        if lower.contains("executive briefing") || lower.contains("briefing webpage") || lower.contains("interactive briefing") || lower.contains("브리핑 웹페이지") || lower.contains("경영 브리핑") || lower.contains("인터랙티브 브리핑") || lower.contains("ブリーフィング") || lower.contains("简报网页") || lower.contains("簡報網頁") {
            return .generateInteractiveBriefingHTML
        }

        // Vision Instance Mask + Grounded Shadow Product Studio Packshot
        if hasImages && (lower.contains("packshot") || lower.contains("product studio") || lower.contains("grounded shadow") || lower.contains("제품 스튜디오") || lower.contains("상품 스튜디오") || lower.contains("제품 팩샷") || lower.contains("스튜디오 컷") || lower.contains("商品写真") || lower.contains("产品图") || lower.contains("商品圖")) {
            let style = (lower.contains("dark") || lower.contains("midnight") || lower.contains("다크") || lower.contains("어두")) ? "dark" : ((lower.contains("warm") || lower.contains("웜") || lower.contains("따뜻")) ? "warm" : "clean")
            return .generateProductStudioPackshot(style: style)
        }

        // Vision 26 + FoundationModels Batch Receipt & Invoice Expense Ledger (.csv)
        if !hasVideos && !hasAudio && (lower.contains("expense ledger") || lower.contains("expense csv") || lower.contains("지출 장부") || lower.contains("경비 장부") || lower.contains("가계부") || lower.contains("영수증 정산") || lower.contains("経費精算") || lower.contains("报销单") || lower.contains("報銷單")) {
            return .extractExpenseLedgerCSV
        }

        // Speech + AVFoundation + CoreGraphics + FoundationModels Audiogram Quote Video (.mp4)
        if (hasAudio || hasVideos) && (lower.contains("audiogram") || lower.contains("오디오그램") || lower.contains("명언 영상") || lower.contains("オーディオグラム") || lower.contains("音频视频") || lower.contains("音訊影片") || lower.contains("audiogramm") || lower.contains("audiograma")) {
            return .createAudiogramQuoteVideo
        }

        // Deterministic Data Profiler + FoundationModels Interactive Data Dashboard (.html)
        if !hasVideos && !hasAudio && (lower.contains("data dashboard") || lower.contains("interactive dashboard") || lower.contains("데이터 대시보드") || lower.contains("인터랙티브 대시보드") || lower.contains("ダッシュボード") || lower.contains("仪表盘") || lower.contains("儀表板")) {
            return .generateInteractiveDataDashboardHTML
        }

        // ImageIO EXIF/GPS + Vision + FoundationModels Interactive Travel Geo-Journal (.html)
        if hasImages && (lower.contains("travel photo") || lower.contains("photo journal") || lower.contains("geo-journal") || lower.contains("여행 저널") || lower.contains("여행 지도") || lower.contains("포토 저널") || lower.contains("旅行ジャーナル") || lower.contains("旅行日志") || lower.contains("旅行日誌")) {
            return .generateTravelPhotoJournalHTML
        }

        // Vision + WCAG + FoundationModels Brand Color System Style Guide (.html)
        if hasImages && (lower.contains("color system") || lower.contains("style guide") || lower.contains("design token") || lower.contains("브랜드 컬러") || lower.contains("컬러 시스템") || lower.contains("스타일 가이드") || lower.contains("カラーシステム") || lower.contains("品牌色") || lower.contains("设计规范") || lower.contains("設計規範")) {
            return .generateBrandColorSystemHTML
        }

        // Speech + FoundationModels Interactive Podcast Show Notes (.html)
        if (hasAudio || hasVideos) && (lower.contains("show notes") || lower.contains("shownotes") || lower.contains("쇼노트") || lower.contains("방송 노트") || lower.contains("ショーノート") || lower.contains("节目笔记") || lower.contains("節目筆記")) {
            return .generateInteractivePodcastShowNotesHTML
        }

        // Vision FeaturePrint + FoundationModels Interactive Video Scene Storyboard (.html)
        if hasVideos && (lower.contains("interactive storyboard") || lower.contains("scene storyboard") || lower.contains("비전 스토리보드") || lower.contains("인터랙티브 스토리보드") || lower.contains("장면 스토리보드") || lower.contains("씬 스토리보드") || lower.contains("ストーリーボード") || lower.contains("分镜")) {
            return .generateInteractiveVideoStoryboardHTML
        }

        // Vision + WCAG 2.1 + FoundationModels UI / Screenshot Design Audit (.html)
        if hasImages && (lower.contains("ui audit") || lower.contains("ux audit") || lower.contains("design audit") || lower.contains("wcag") || lower.contains("ui 디자인 감사") || lower.contains("디자인 감사") || lower.contains("접근성 감사") || lower.contains("스펙 시트") || lower.contains("デザイン監査") || lower.contains("设计审计")) {
            return .generateUIDesignAuditHTML
        }

        // SoundAnalysis + AVFoundation Acoustic Event Highlight Clipper
        if (hasAudio || hasVideos) && (lower.contains("sound event highlight") || lower.contains("soundanalysis") || lower.contains("peak highlight clip") || lower.contains("사운드 이벤트 하이라이트") || lower.contains("음향 하이라이트") || lower.contains("박수 구간") || lower.contains("웃음 구간") || lower.contains("サウンドハイライト")) {
            let soundHint: String? = lower.contains("applause") || lower.contains("박수") ? "applause"
                : (lower.contains("laughter") || lower.contains("웃음") ? "laughter"
                : (lower.contains("music") || lower.contains("음악") ? "music" : nil))
            return .extractSoundEventHighlightClip(targetSoundHint: soundHint)
        }

        // Vision Foreground Mask + CoreImage + SceneKit -> True 3D AR Spatial Model (.usdz)
        if hasImages && (lower.contains("usdz") || lower.contains("3d ar") || lower.contains("ar model") || lower.contains("3d model") || lower.contains("3d 모델") || lower.contains("ar 모델") || lower.contains("3d 공간 모델") || lower.contains("3dモデル") || lower.contains("3d模型") || lower.contains("3d-modell") || lower.contains("modelo 3d") || lower.contains("modèle 3d") || lower.contains("modello 3d")) {
            return .generateSpatial3DUSDZ
        }

        // Vision Foreground Mask + CoreImage + FoundationModels -> Interactive 3D Spatial Depth Parallax Card (.html)
        if hasImages && (lower.contains("spatial depth") || lower.contains("spatial card") || lower.contains("3d spatial") || lower.contains("parallax") || lower.contains("3d 카드") || lower.contains("공간 카드") || lower.contains("입체 카드") || lower.contains("시차 카드") || lower.contains("3d空間") || lower.contains("视差") || lower.contains("視差")) {
            return .generateSpatialParallaxCardHTML
        }

        // ImageIO EXIF/GPS + AVFoundation ISO6709 + Vision + FoundationModels -> Geospatial Route (.gpx)
        if (hasImages || hasVideos) && (lower.contains("gpx") || lower.contains("gps route") || lower.contains("apple maps route") || lower.contains("gps 경로") || lower.contains("경로 지도") || lower.contains("여행 경로") || lower.contains("ルートマップ") || lower.contains("gps路线") || lower.contains("gps路線") || lower.contains("gps-route") || lower.contains("ruta gps") || lower.contains("itinéraire gps") || lower.contains("percorso gps") || lower.contains("rota gps")) {
            return .generateGeospatialRouteGPX
        }

        // Two-Host AI Podcast Dialogue Studio (.m4a)
        if fileCount > 0 && (lower.contains("two-host") || lower.contains("2-host") || lower.contains("podcast discussion") || lower.contains("ai podcast") || lower.contains("두 명") || lower.contains("대화형 팟캐스트") || lower.contains("대화 팟캐스트") || lower.contains("対談ポッドキャスト") || lower.contains("双人播客") || lower.contains("雙人播客") || lower.contains("dialog-podcast") || lower.contains("dos presentadores") || lower.contains("deux animateurs") || lower.contains("due conduttori") || lower.contains("dois apresentadores")) {
            return .generateTwoHostAIPodcast
        }

        // AST-Lite Parser + FoundationModels -> Interactive Code Architecture Blueprint (.html)
        if fileCount > 0 && (lower.contains("architecture blueprint") || lower.contains("code architecture") || lower.contains("코드 아키텍처") || lower.contains("아키텍처 청사진") || lower.contains("코드 구조도") || lower.contains("アーキテクチャ図") || lower.contains("代码架构") || lower.contains("程式碼架構") || lower.contains("code-architektur") || lower.contains("arquitectura de código") || lower.contains("architecture du code") || lower.contains("architettura del codice") || lower.contains("arquitetura de código")) {
            return .generateCodeArchitectureBlueprintHTML
        }

        // Vision Contour + Multi-Tone Color-Layer Vectorizer -> Crisp Scalable SVG (.svg)
        if hasImages && (lower.contains(".svg") || lower.contains("svg") || lower.contains("vectorize") || lower.contains("벡터화") || lower.contains("벡터로") || lower.contains("ベクター") || lower.contains("矢量") || lower.contains("向量") || lower.contains("vektorisier") || lower.contains("vectorizar") || lower.contains("vectoriser") || lower.contains("vettorial")) {
            return .vectorizeImageToSVG(colorLayers: 5)
        }

        // Apple Books Native EPUB 3.3 Publisher (.epub)
        if fileCount > 0 && (lower.contains(".epub") || lower.contains("epub") || lower.contains("apple books") || lower.contains("ebook") || lower.contains("전자책") || lower.contains("이북") || lower.contains("電子書籍") || lower.contains("电子书") || lower.contains("電子書") || lower.contains("libro electrónico") || lower.contains("livre numérique")) {
            return .publishEBookEPUB
        }

        // Apply 3D .cube Color LUT or Transfer Reference Photo Color Look (Metal CIColorCube)
        if hasImages && ((lower.contains("apply") && (lower.contains("lut") || lower.contains(".cube"))) || (lower.contains("transfer") && lower.contains("color")) || lower.contains("lut 적용") || lower.contains("색감 이식") || lower.contains("색감 적용") || lower.contains("색감 복사") || lower.contains("色合わせ") || lower.contains("仿色")) {
            return .applyColorLUT(intensity: 0.90)
        }

        // Cinematic Film Color DNA -> 17x17x17 3D LUT (.cube)
        if (hasImages || hasVideos) && (lower.contains(".cube") || lower.contains("3d lut") || lower.contains("color dna") || lower.contains("film lut") || lower.contains("lut") || lower.contains("색감 추출") || lower.contains("필름 색감") || lower.contains("컬러 그레이딩") || lower.contains("カラーグレーディング") || lower.contains("调色") || lower.contains("調色")) {
            return .extractCinematicLUT
        }

        // Accelerate vDSP 32-Band FFT Beat-Synced Kinetic Visualizer Video (.mp4)
        if (hasAudio || hasVideos) && (lower.contains("beat-synced") || lower.contains("beat visualizer") || lower.contains("bpm") || lower.contains("fft") || lower.contains("spectrum visualizer") || lower.contains("music visualizer") || lower.contains("비트 싱크") || lower.contains("비트 비주얼라이저") || lower.contains("스펙트럼 영상") || lower.contains("ビートビジュアライザー") || lower.contains("节拍可视化") || lower.contains("節拍視覺化")) {
            return .createBeatSyncedVisualizerVideo
        }

        // Interactive Kanban Action & Decision Sprint Board (.html)
        if fileCount > 0 && (lower.contains("kanban") || lower.contains("action board") || lower.contains("sprint board") || lower.contains("칸반") || lower.contains("액션 보드") || lower.contains("스프린트 보드") || lower.contains("업무 보드") || lower.contains("カンバン") || lower.contains("看板") || lower.contains("tablero kanban") || lower.contains("tableau kanban")) {
            return .generateInteractiveKanbanHTML
        }

        // Standard MIDI (.mid) -> Studio Piano / Electric / Synth Audio (.m4a)
        if fileCount > 0 && (lower.contains("midi") || lower.contains(".mid") || lower.contains("미디")) && (lower.contains("render") || lower.contains("audio") || lower.contains(".m4a") || lower.contains("rhodes") || lower.contains("synth") || lower.contains("오디오") || lower.contains("연주") || lower.contains("合成") || lower.contains("피아노 오디오")) {
            let timbre = (lower.contains("electric") || lower.contains("rhodes") || lower.contains("일렉"))
                ? "electric"
                : ((lower.contains("synth") || lower.contains("신스")) ? "synth" : "piano")
            return .renderMIDIToAudio(timbre: timbre)
        }

        // Audio / Video -> Editable Standard MIDI Score (.mid) via Accelerate FFT + Chromagram
        if (hasAudio || hasVideos) && (lower.contains("midi") || lower.contains(".mid") || lower.contains("미디") || lower.contains("악보") || lower.contains("멜로디 추출") || lower.contains("楽譜") || lower.contains("ピアノロール") || lower.contains("扒谱") || lower.contains("樂譜") || lower.contains("partitura") || lower.contains("partition")) {
            return .transcribeAudioToMIDI
        }

        // Accelerate vDSP STFT Vocal & Karaoke Instrumental Stem Separator (.m4a)
        if (hasAudio || hasVideos) && (lower.contains("stem") || lower.contains("karaoke") || lower.contains("acapella") || (lower.contains("vocal") && (lower.contains("separat") || lower.contains("remov") || lower.contains("isolat") || lower.contains("extract") || lower.contains("only"))) || lower.contains("보컬 분리") || lower.contains("보컬 제거") || lower.contains("보컬 추출") || lower.contains("반주") || lower.contains("mr 추출") || lower.contains("mr 제거") || lower.contains("노래방") || lower.contains("カラオケ") || lower.contains("ボーカル分離") || lower.contains("伴奏") || lower.contains("人声分离") || lower.contains("人聲分離")) {
            let mode: String
            if (lower.contains("vocals only") || lower.contains("acapella") || lower.contains("보컬만") || lower.contains("아카펠라")) && !lower.contains("instrumental") && !lower.contains("반주") {
                mode = "vocals"
            } else if (lower.contains("remove vocal") || lower.contains("karaoke only") || lower.contains("보컬 제거") || lower.contains("반주만")) && !lower.contains("separat") && !lower.contains("분리") {
                mode = "instrumental"
            } else {
                mode = "both"
            }
            return .separateAudioStems(mode: mode)
        }

        // AVAudioEnvironmentNode 3D Spatial / 8D Binaural Audio (.m4a)
        if (hasAudio || hasVideos) && (lower.contains("8d") || lower.contains("binaural") || lower.contains("hrtf") || (lower.contains("spatial") && (lower.contains("audio") || lower.contains("sound") || lower.contains("3d"))) || lower.contains("공간 음향") || lower.contains("공간음향") || lower.contains("입체 음향") || lower.contains("입체음향") || lower.contains("立体音響") || lower.contains("空间音频") || lower.contains("空間音訊")) {
            let preset = (lower.contains("hall") || lower.contains("concert") || lower.contains("콘서트") || lower.contains("공연장"))
                ? "concertHall"
                : ((lower.contains("studio") || lower.contains("스튜디오")) ? "studio" : "orbit8d")
            return .renderSpatial3DAudio(preset: preset)
        }

        // Vision-Aligned Before/After Liquid Wipe Reveal Video (.mp4)
        if hasImages && fileCount >= 2 && (lower.contains("wipe") || lower.contains("와이프") || (lower.contains("reveal") && lower.contains("video"))) {
            return .createDepthParallaxVideo(motionStyle: "beforeAfterWipe")
        }

        // Vision 2.5D Neural Depth-Parallax Cinema Photo-to-Video (.mp4)
        if hasImages && (lower.contains("depth-parallax") || lower.contains("parallax video") || lower.contains("2.5d") || lower.contains("bring this photo to life") || lower.contains("dolly zoom") || lower.contains("깊이 패럴랙스") || lower.contains("입체 영상") || lower.contains("움직이는 사진") || lower.contains("立体動画") || lower.contains("视差视频") || lower.contains("視差影片")) {
            let style = (lower.contains("dolly") || lower.contains("돌리")) ? "dollyZoom" : "orbit"
            return .createDepthParallaxVideo(motionStyle: style)
        }

        // CoreText Font Specimen & Typography Studio (.ttf/.otf -> .html)
        if fileCount > 0 && (lower.contains("type specimen") || lower.contains("font specimen") || lower.contains("coretext") || lower.contains("폰트 시편") || lower.contains("서체 견본") || lower.contains("폰트 견본") || lower.contains("フォント見本") || lower.contains("字体样本") || lower.contains("字體樣本")) {
            return .generateFontSpecimenStudio
        }

        // Multi-Document NLEmbedding + FoundationModels Cited Research Matrix (.html)
        if fileCount >= 2 && (lower.contains("research matrix") || lower.contains("citation matrix") || lower.contains("cross-check") || lower.contains("conflict brief") || lower.contains("교차 검증") || lower.contains("교차 분석") || lower.contains("리서치 매트릭스") || lower.contains("모순 분석") || lower.contains("クロスチェック") || lower.contains("交叉验证") || lower.contains("交叉驗證")) {
            return .synthesizeMultiDocumentResearchMatrix
        }

        // Audio -> CoreHaptics Tactile Pattern (.ahap)
        if (hasAudio || hasVideos) && (lower.contains("ahap") || lower.contains("haptic") || lower.contains("corehaptics") || lower.contains("tactile") || lower.contains("진동 패턴") || lower.contains("햅틱") || lower.contains("触覚") || lower.contains("触感") || lower.contains("觸感") || lower.contains("haptisch") || lower.contains("haptique") || lower.contains("háptic")) {
            let preset: String = {
                if lower.contains("bass") || lower.contains("drop") || lower.contains("베이스") { return "bassDrop" }
                if lower.contains("crisp") || lower.contains("sharp") || lower.contains("ui") || lower.contains("또렷") { return "crispUI" }
                if lower.contains("cinema") || lower.contains("rumble") || lower.contains("시네마") { return "cinema" }
                return "balanced"
            }()
            return .generateHapticPatternAHAP(preset: preset)
        }

        // macOS Dynamic Light/Dark Appearance Wallpaper (.heic)
        if hasImages && (lower.contains("dynamic wallpaper") || lower.contains("appearance wallpaper") || (lower.contains("light") && lower.contains("dark") && lower.contains("wallpaper")) || lower.contains("다이나믹 배경") || lower.contains("다이내믹 배경") || lower.contains("라이트/다크 배경") || lower.contains("ダイナミック壁紙") || lower.contains("动态壁纸") || lower.contains("動態桌布")) {
            return .createDynamicAppearanceWallpaperHEIC
        }

        // Vision AI Human Body Pose & Biomechanics HUD (.png / .mp4)
        if (hasImages || hasVideos) && (lower.contains("body pose") || lower.contains("full-body pose") || lower.contains("biomechanic") || lower.contains("skeleton") || lower.contains("joint angle") || lower.contains("pose hud") || lower.contains("자세 분석") || lower.contains("스켈레톤") || lower.contains("관절 각도") || lower.contains("폼 체크") || lower.contains("姿勢分析") || lower.contains("姿态分析") || lower.contains("姿態分析")) {
            let style = lower.contains("clinic") ? "clinical" : (lower.contains("minimal") || lower.contains("white") ? "minimal" : "neon")
            return .analyzeBodyPoseBiomechanics(style: style)
        }

        // Apple Music-Style Synced Lyric Video (.mp4)
        if fileCount > 0 && (lower.contains("lyric video") || lower.contains("kinetic lyric") || (lower.contains("synced lyric") && lower.contains("video")) || lower.contains("가사 영상") || lower.contains("리릭 비디오") || lower.contains("歌詞動画") || lower.contains("歌词视频") || lower.contains("歌詞影片")) {
            let aspect = (lower.contains("16:9") || lower.contains("widescreen") || lower.contains("landscape") || lower.contains("가로")) ? "landscape" : "portrait"
            return .createSyncedLyricVideo(aspect: aspect)
        }

        // Synced LRC Lyrics Export (.lrc)
        if fileCount > 0 && (lower.contains(".lrc") || lower.contains("lrc lyric") || lower.contains("synced lrc") || lower.contains("싱크 가사") || lower.contains("lrc 변환") || lower.contains("가사 파일")) {
            return .convertToLRCLyrics
        }

        // AVAudioEngine Offline Mastering & Mood Styles (.m4a)
        if (hasAudio || hasVideos) && (lower.contains("lo-fi") || lower.contains("lofi") || lower.contains("slowed") || lower.contains("nightcore") || lower.contains("broadcast radio") || lower.contains("studio master") || lower.contains("true-peak limiter") || (lower.contains("master") && (lower.contains("lufs") || lower.contains("track") || lower.contains("eq") || lower.contains("audio"))) || lower.contains("로파이") || lower.contains("슬로우") || lower.contains("나이트코어") || lower.contains("마스터링") || lower.contains("マスタリング") || lower.contains("母带")) {
            let preset: String = {
                if lower.contains("lo-fi") || lower.contains("lofi") || lower.contains("vinyl") || lower.contains("로파이") { return "lofi" }
                if lower.contains("slowed") || lower.contains("슬로우") { return "slowed" }
                if lower.contains("nightcore") || lower.contains("나이트코어") { return "nightcore" }
                if lower.contains("broadcast") || lower.contains("radio") || lower.contains("방송") { return "broadcast" }
                return "master"
            }()
            var lufs = -14.0
            if let regex = try? NSRegularExpression(pattern: #"-(\d{1,2})\s*(?:lufs|db)?"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: lower, range: NSRange(location: 0, length: (lower as NSString).length)),
               let r = Range(m.range(at: 1), in: lower),
               let v = Double(lower[r]), v >= 6 && v <= 24 {
                lufs = -v
            }
            return .masterOrStyleAudio(preset: preset, targetLUFS: lufs)
        }

        // SQLite Database On-Device Explorer / CSV / JSON Export
        if fileCount > 0 && (lower.contains("sqlite") || ((lower.contains("database") || lower.contains(".db") || lower.contains("데이터베이스")) && (lower.contains("table") || lower.contains("schema") || lower.contains("explor") || lower.contains("csv") || lower.contains("json") || lower.contains("html") || lower.contains("테이블") || lower.contains("스키마")))) {
            let fmt = lower.contains("csv") ? "csv" : (lower.contains("json") ? "json" : "html")
            var tableFilter: String?
            if let regex = try? NSRegularExpression(pattern: #"['\"]([A-Za-z0-9_]+)['\"]"#),
               let m = regex.firstMatch(in: prompt, range: NSRange(location: 0, length: (prompt as NSString).length)),
               let r = Range(m.range(at: 1), in: prompt) {
                tableFilter = String(prompt[r])
            }
            return .exportSQLiteStudioReport(format: fmt, tableFilter: tableFilter)
        }

        // Binary Adobe Swatch Exchange (.ase) Color Palette Extractor
        if hasImages && (lower.contains(".ase") || lower.contains("adobe swatch") || lower.contains("swatch palette") || lower.contains("스와치") || lower.contains("スウォッチ") || lower.contains("色板") || lower.range(of: #"\base\b"#, options: .regularExpression) != nil) {
            var count = 8
            if let regex = try? NSRegularExpression(pattern: #"\b(\d{1,2})\s*(?:-?\s*color|swatch|색|컬러)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: lower, range: NSRange(location: 0, length: (lower as NSString).length)),
               let r = Range(m.range(at: 1), in: lower),
               let v = Int(lower[r]), v >= 4 && v <= 16 {
                count = v
            }
            return .extractColorSwatchASE(swatchCount: count)
        }

        // Camera RAW Film Lab (CIRAWFilter)
        if hasImages && (lower.contains("camera raw") || lower.contains("develop raw") || lower.contains("ciraw") || lower.contains("raw 현상") || lower.contains("로우 현상") || lower.contains("raw現像") || lower.contains("raw冲洗") || (lower.contains("raw") && (lower.contains("develop") || lower.contains("p3") || lower.contains("hdr") || lower.contains("filmic") || lower.contains("mono") || lower.contains("ev") || lower.contains("현상")))) {
            let preset: String = {
                if lower.contains("hdr") || lower.contains("highlight") || lower.contains("recover") || lower.contains("하이라이트") || lower.contains("역광") { return "hdrRecover" }
                if lower.contains("warm") || lower.contains("filmic") || lower.contains("portra") || lower.contains("필름") || lower.contains("따뜻") { return "filmicWarm" }
                if lower.contains("mono") || lower.contains("noir") || lower.contains("흑백") || lower.contains("모노") { return "editorialMono" }
                if lower.contains("vivid") || lower.contains("chrome") || lower.contains("선명") { return "vivid" }
                if lower.contains("high-key") || lower.contains("highkey") || lower.contains("airy") { return "highKey" }
                return "natural"
            }()
            var ev = 0.0
            if let regex = try? NSRegularExpression(pattern: #"([+-]?\d(?:\.\d)?)\s*ev\b|\bev\s*([+-]?\d(?:\.\d)?)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: lower, range: NSRange(location: 0, length: (lower as NSString).length)) {
                let rawStr: String? = Range(m.range(at: 1), in: lower).map { String(lower[$0]) }
                    ?? Range(m.range(at: 2), in: lower).map { String(lower[$0]) }
                if let rawStr, let v = Double(rawStr) { ev = min(max(v, -3.0), 3.0) }
            }
            let outFmt = lower.contains(".png") || lower.contains(" png") ? "png" : (lower.contains("tiff") ? "tiff" : (lower.contains("jpg") || lower.contains("jpeg") ? "jpg" : "heic"))
            return .developCameraRAW(preset: preset, exposureEV: ev, outputFormat: outFmt)
        }

        // Apple Wallet Pass Studio (.pkpass)
        if lower.contains("pkpass") || lower.contains("wallet pass") || lower.contains("apple wallet") || lower.contains("boarding pass") || lower.contains("애플 월렛") || lower.contains("월렛 패스") || lower.contains("탑승권") || lower.contains("보딩패스") || lower.contains("ウォレット") || lower.contains("搭乗券") || lower.contains("登机牌") {
            let style: String? = {
                if lower.contains("boarding") || lower.contains("flight") || lower.contains("탑승권") || lower.contains("보딩") { return "boardingPass" }
                if lower.contains("coupon") || lower.contains("voucher") || lower.contains("쿠폰") { return "coupon" }
                if lower.contains("store") || lower.contains("member") || lower.contains("loyalty") || lower.contains("멤버십") { return "storeCard" }
                if lower.contains("event") || lower.contains("ticket") || lower.contains("concert") || lower.contains("티켓") { return "eventTicket" }
                return nil
            }()
            return .createWalletPassPKPass(styleHint: style, titleHint: nil, promptContext: prompt)
        }

        // MusicXML 4.0 Sheet Music Transcriber & Transposer (.musicxml / .mxl)
        if fileCount > 0 && (lower.contains("musicxml") || lower.contains(".mxl") || lower.contains("sheet music") || lower.contains("engraved score") || lower.contains("악보") || lower.contains("오선지") || lower.contains("楽譜") || lower.contains("五線譜") || lower.contains("乐谱") || lower.contains("partitura")) {
            var semi = 0
            if let regex = try? NSRegularExpression(pattern: #"([+-]?\d{1,2})\s*(?:semitones?|steps?|keys?|반음|키|半音)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: lower, range: NSRange(location: 0, length: (lower as NSString).length)),
               let r = Range(m.range(at: 1), in: lower),
               let v = Int(lower[r]) {
                semi = max(-12, min(12, v))
                if semi > 0 && (lower.contains("down") || lower.contains("내려") || lower.contains("낮춰") || lower.contains("下げ")) {
                    semi = -semi
                }
            }
            return .generateMusicXMLScore(titleHint: nil, transposeSemitones: semi)
        }

        // Anki Spaced-Repetition Flashcard Deck Studio (.apkg)
        if lower.contains("anki") || lower.contains(".apkg") || lower.contains("apkg") || lower.contains("spaced repetition") || lower.contains("spaced-repetition") || lower.contains("안키") || lower.contains("암기 덱") || lower.contains("暗記デッキ") || lower.contains("闪卡") {
            var count = 12
            if let regex = try? NSRegularExpression(pattern: #"\b(\d{1,2})\s*(?:-?\s*cards?|flashcards?|장|개|枚|张|張)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: lower, range: NSRange(location: 0, length: (lower as NSString).length)),
               let r = Range(m.range(at: 1), in: lower),
               let v = Int(lower[r]), v >= 3 && v <= 40 {
                count = v
            }
            return .generateAnkiFlashcardDeck(deckTitle: nil, cardCount: count, promptTopic: fileCount == 0 ? prompt : nil)
        }

        // Computational Long-Exposure, Light Trails & Action Chrono-Sequence (.png)
        if (hasVideos || (hasImages && fileCount >= 2)) && (lower.contains("long exposure") || lower.contains("long-exposure") || lower.contains("light trail") || lower.contains("star trail") || lower.contains("chrono") || lower.contains("stroboscopic") || lower.contains("장노출") || lower.contains("빛 궤적") || lower.contains("빛궤적") || lower.contains("잔상") || lower.contains("연속 동작") || lower.contains("長時間露光") || lower.contains("长曝光") || lower.contains("光轨")) {
            let mode = (lower.contains("chrono") || lower.contains("stroboscopic") || lower.contains("잔상") || lower.contains("연속"))
                ? "chrono"
                : ((lower.contains("trail") || lower.contains("star") || lower.contains("neon") || lower.contains("궤적") || lower.contains("光轨")) ? "lightTrails" : "silky")
            var frames = mode == "chrono" ? 8 : 18
            if let regex = try? NSRegularExpression(pattern: #"\b(\d{1,2})\s*(?:-?\s*frames?|shots?|프레임|장|枚|帧)"#, options: .caseInsensitive),
               let m = regex.firstMatch(in: lower, range: NSRange(location: 0, length: (lower as NSString).length)),
               let r = Range(m.range(at: 1), in: lower),
               let v = Int(lower[r]), v >= 4 && v <= 28 {
                frames = v
            }
            return .createComputationalLongExposure(mode: mode, frameCount: frames, stabilize: !lower.contains("no stabilize"))
        }

        // POSIX Unified Diff Patch Generator (.diff)
        if fileCount >= 2 && (lower.contains(".diff") || lower.contains(".patch") || lower.contains("unified diff") || lower.contains("git diff") || lower.contains("패치") || lower.contains("디프") || lower.contains("差分パッチ")) {
            return .generateUnifiedDiffPatch(contextLines: 3)
        }

        // Apple Property List (.plist) & Xcode String Catalog (.xcstrings) Studio
        if fileCount > 0 && (lower.contains("xcstrings") || lower.contains("string catalog") || lower.contains("localization audit") || lower.contains("localization coverage") || lower.contains("번역 누락") || lower.contains(".plist") || lower.contains("plist") || lower.contains("property list") || lower.contains("bplist")) {
            let targetFmt: String = {
                if lower.contains("csv") { return "csv" }
                if lower.contains("json") && !lower.contains("json to plist") { return "json" }
                if lower.contains("binary") || lower.contains("bplist") || lower.contains("바이너리") { return "binary" }
                if lower.contains("xml") { return "xml" }
                return "inspect"
            }()
            return .convertOrAuditPlistOrCatalog(targetFormat: targetFmt)
        }

        // Native Excel (.xlsx) Workbook Studio
        if fileCount > 0 && (lower.contains(".xlsx") || lower.contains("excel") || lower.contains("workbook") || lower.contains("엑셀") || lower.contains("エクセル") || lower.contains("工作簿")) {
            let targetFmt: String = {
                if (lower.contains("to csv") || lower.contains("csv로") || lower.contains("export") && lower.contains("csv") || lower.contains("-> csv")) { return "csv" }
                if (lower.contains("to json") || lower.contains("json로") || lower.contains("json으로") || lower.contains("structured json") || lower.contains("-> json")) { return "json" }
                return "xlsx"
            }()
            return .createOrConvertExcelXLSX(targetFormat: targetFmt, titleHint: nil, promptTopic: prompt)
        }

        // Native Word (.docx) Document Studio
        if fileCount > 0 && (lower.contains(".docx") || lower.contains("word doc") || lower.contains("word file") || lower.contains("워드 문서") || lower.contains("워드 파일") || lower.contains("ワード")) {
            let targetFmt: String = {
                if lower.contains("to pdf") || lower.contains("archival pdf") || lower.contains("pdf로") || lower.contains("-> pdf") { return "pdf" }
                if lower.contains("markdown") || lower.contains(".md") || lower.contains("마크다운") { return "md" }
                if lower.contains("to txt") || lower.contains("plain text") { return "txt" }
                return "docx"
            }()
            return .createOrConvertWordDOCX(targetFormat: targetFmt, titleHint: nil, promptTopic: prompt)
        }

        // Zero-Knowledge AES-256-GCM Encrypted Studio Vault (.myvault)
        if fileCount > 0 && (lower.contains(".myvault") || lower.contains("aes-256") || lower.contains("aes256") || lower.contains("zero-knowledge") || lower.contains("studio vault") || lower.contains("vault") && (lower.contains("encrypt") || lower.contains("decrypt") || lower.contains("unlock") || lower.contains("lock")) || lower.contains("볼트") || (lower.contains("암호화") || lower.contains("복호화")) && !hasPDFs) {
            let mode = (lower.contains("decrypt") || lower.contains("unlock") || lower.contains("복호화") || lower.contains("잠금 해제") || lower.contains("잠금해제") || lower.contains("復号") || lower.contains("解密")) ? "decrypt" : "auto"
            let quoted = extractQuotedText(in: prompt)
            return .encryptOrDecryptVault(mode: mode, passphrase: quoted, hint: nil)
        }

        // Invisible SHA-256 PNG Provenance Watermark Seal
        if hasImages && ((lower.contains("invisible") && (lower.contains("seal") || lower.contains("watermark"))) || lower.contains("provenance seal") || lower.contains("steganograph") || lower.contains("비가시") || lower.contains("숨겨진 워터마크") || lower.contains("不可視") || lower.contains("隐形水印")) {
            let isVerify = lower.contains("verify") || lower.contains("read") || lower.contains("inspect") || lower.contains("check") || lower.contains("검증") || lower.contains("확인") || lower.contains("읽")
            let msg = extractQuotedText(in: prompt)
            return .applyOrInspectInvisibleImageSeal(mode: isVerify ? "verify" : "embed", message: msg, author: nil)
        }

        // Apple Security X.509 SSL/TLS Certificate Lab
        if fileCount > 0 && (lower.contains("x.509") || lower.contains("x509") || lower.contains(".pem") || lower.contains(".der") || lower.contains(".crt") || lower.contains(".cer") || ((lower.contains("ssl") || lower.contains("tls")) && lower.contains("cert")) || lower.contains("인증서") || lower.contains("証明書") || lower.contains("证书") || lower.contains("證書")) {
            let targetFmt: String = {
                if lower.contains("to der") || lower.contains("binary der") || lower.contains("(.der)") || lower.contains("der로") { return "der" }
                if lower.contains("to pem") || lower.contains("base64 pem") || lower.contains("(.pem)") || lower.contains("pem으로") { return "pem" }
                return "inspect"
            }()
            return .inspectOrConvertCertificate(targetFormat: targetFmt)
        }

        // Jupyter Notebook (.ipynb) Lab & CSV EDA Generator
        if fileCount > 0 && (lower.contains("ipynb") || lower.contains("jupyter") || lower.contains("주피터") || lower.contains("eda notebook")) {
            let targetFmt: String = {
                if lower.contains(".py") || lower.contains("python script") || lower.contains("extract code") || lower.contains("to py") { return "py" }
                if lower.contains("to pdf") || lower.contains("pdf report") || lower.contains("pdf로") { return "pdf" }
                if lower.contains("markdown") || lower.contains(".md") || lower.contains("마크다운") { return "md" }
                return "ipynb"
            }()
            return .processOrCreateJupyterNotebook(targetFormat: targetFmt, promptTopic: nil)
        }

        // RFC 5322 Email (.eml) Inspector, Attachment Extractor & Archiver
        if fileCount > 0 && (lower.contains(".eml") || lower.contains("spf/dkim") || lower.contains("rfc 5322") || ((lower.contains("email") || lower.contains("이메일")) && (lower.contains("extract") && lower.contains("attachment") || lower.contains("첨부파일 추출") || lower.contains("archive this email")))) {
            let mode: String = {
                if lower.contains("extract") || lower.contains("attachment") || lower.contains("첨부파일") { return "extractAttachments" }
                if lower.contains("pdf") || lower.contains("archive") || lower.contains("보관") { return "pdf" }
                if lower.contains("reply") || lower.contains("summar") || lower.contains("답장") || lower.contains("요약") { return "summarizeAndReply" }
                return "inspect"
            }()
            return .processEmailEML(mode: mode)
        }

        // Accelerate vDSP Forensic Audio Spectrogram & Lossless Cutoff Audit
        if (hasAudio || hasVideos) && (lower.contains("spectrogram") || lower.contains("fake flac") || lower.contains("true lossless") || lower.contains("brickwall") || lower.contains("cutoff audit") || lower.contains("스펙트로그램") || lower.contains("무손실 검증") || lower.contains("スペクトログラム") || lower.contains("频谱图") || lower.contains("頻譜圖")) {
            let palette = lower.contains("aurora") ? "aurora" : (lower.contains("viridis") ? "viridis" : (lower.contains("ice") ? "ice" : "magma"))
            let scale = (lower.contains("linear") || lower.contains("선형")) ? "linear" : "log"
            return .analyzeAudioSpectrogram(colorMap: palette, scale: scale)
        }

        // Comic / Manga Archive (.cbz) Studio
        if fileCount > 0 && (lower.contains(".cbz") || lower.contains("comic archive") || lower.contains("comic book") || lower.contains("manga archive") || lower.contains("만화책") || lower.contains("코믹 아카이브")) {
            let isRTL = lower.contains("manga") || lower.contains("rtl") || lower.contains("right-to-left") || lower.contains("우철") || lower.contains("망가")
            return .createOrInspectComicCBZ(titleHint: nil, isMangaRTL: isRTL)
        }

        // Offline Native Mermaid Diagram (.mmd) Studio
        if fileCount > 0 && (lower.contains("mermaid") || lower.contains(".mmd") || lower.contains("flowchart") || lower.contains("sequence diagram") || lower.contains("머메이드") || lower.contains("플로우차트") || lower.contains("순서도")) {
            let dType = lower.contains("seq") || lower.contains("시퀀스") ? "sequence" : (lower.contains("state") || lower.contains("상태") ? "state" : (lower.contains("lr") || lower.contains("horiz") || lower.contains("가로") ? "lr" : "flowchart"))
            return .createOrInspectMermaidDiagram(diagramType: dType, promptTopic: prompt)
        }

        // Structured Config Transcoder (YAML <-> TOML <-> JSON)
        if fileCount > 0 && (lower.contains("yaml") || lower.contains(".yml") || lower.contains("toml")) && (lower.contains("json") || lower.contains("yaml") || lower.contains("toml") || lower.contains("convert") || lower.contains("transcode") || lower.contains("변환")) {
            let targetFmt: String = {
                if lower.contains("to json") || lower.contains("formatted json") || lower.contains("json으로") || lower.contains("-> json") { return "json" }
                if lower.contains("to toml") || lower.contains("(.toml)") || lower.contains("toml로") || lower.contains("-> toml") { return "toml" }
                if lower.contains("to yaml") || lower.contains("(.yaml)") || lower.contains("yaml로") || lower.contains("-> yaml") { return "yaml" }
                return lower.contains("toml") ? "toml" : "json"
            }()
            return .convertStructuredConfig(targetFormat: targetFmt)
        }

        // PowerPoint OpenXML (.pptx) Studio
        if fileCount > 0 && (lower.contains(".pptx") || lower.contains("powerpoint") || lower.contains("speaker notes") || lower.contains("파워포인트") || (lower.contains("pptx") && (lower.contains("pdf") || lower.contains("markdown") || lower.contains("만들") || lower.contains("변환")))) {
            let targetFmt = lower.contains("to pdf") || lower.contains("widescreen pdf") || lower.contains("pdf로") ? "pdf"
                : ((lower.contains("markdown") || lower.contains(".md") || lower.contains("notes")) && (lower.contains("extract") || lower.contains("추출") || lower.contains("to md")) ? "md" : "pptx")
            let theme = lower.contains("light") || lower.contains("editorial") || lower.contains("라이트") ? "editorial"
                : (lower.contains("emerald") || lower.contains("green") ? "emerald" : (lower.contains("sunset") || lower.contains("warm") ? "sunset" : "midnight"))
            return .createOrConvertPresentationPPTX(targetFormat: targetFmt, theme: theme, slideCount: 6, titleHint: nil, promptTopic: prompt)
        }

        // ChordPro Live Lead Sheet (.cho / .chordpro) Studio
        if fileCount > 0 && (lower.contains("chordpro") || lower.contains(".cho") || lower.contains("lead sheet") || lower.contains("songbook") || lower.contains("fretboard") || lower.contains("strip chord") || lower.contains("코드 악보") || lower.contains("기타 코드")) {
            let targetFmt = lower.contains("pdf") || lower.contains("songbook") ? "pdf"
                : ((lower.contains("strip chord") || lower.contains("clean lyrics") || lower.contains(".txt")) ? "txt" : "cho")
            var semi = 0
            if let rx = try? NSRegularExpression(pattern: #"([+-]\d+)\s*(?:semi|key|키|반음)?"#),
               let m = rx.firstMatch(in: prompt, range: NSRange(location: 0, length: (prompt as NSString).length)) {
                semi = max(-6, min(6, Int((prompt as NSString).substring(with: m.range(at: 1))) ?? 0))
            }
            return .generateOrConvertChordPro(targetFormat: targetFmt, transposeSemitones: semi, titleHint: nil, promptTopic: prompt)
        }

        // OPML 2.0 Mind Map Studio (.opml)
        if fileCount > 0 && (lower.contains(".opml") || lower.contains("opml") || lower.contains("mindnode") || lower.contains("xmind") || (lower.contains("radial mind map"))) {
            if lower.contains("pptx") || lower.contains("powerpoint") {
                return .createOrConvertPresentationPPTX(targetFormat: "pptx", theme: "midnight", slideCount: 6, titleHint: nil, promptTopic: prompt)
            }
            let targetFmt = lower.contains("markdown") || lower.contains(".md") ? "md"
                : (lower.contains("mermaid") || lower.contains(".mmd") ? "mmd" : "opml")
            return .createOrConvertMindMapOPML(targetFormat: targetFmt, titleHint: nil, promptTopic: prompt)
        }

        // Academic BibTeX / RIS Citation Studio (.bib / .ris)
        if fileCount > 0 && (lower.contains("bibtex") || lower.contains(".bib") || lower.contains(".ris") || lower.contains("bibliography") || lower.contains("apa markdown") || lower.contains("참고문헌") || lower.contains("인용 추출")) {
            let targetFmt = lower.contains("to ris") || lower.contains("(.ris)") ? "ris"
                : (lower.contains("csv") ? "csv" : (lower.contains("markdown") || lower.contains("apa list") || lower.contains("apa markdown") ? "md" : "bib"))
            let style = lower.contains("ieee") ? "ieee" : (lower.contains("mla") ? "mla" : (lower.contains("chicago") ? "chicago" : "apa"))
            return .extractOrConvertBibliography(targetFormat: targetFmt, citationStyle: style, promptTopic: prompt)
        }

        // HTTP Archive (.har) Network Trace Forensic Lab
        if fileCount > 0 && (lower.contains(".har") || lower.contains("har trace") || lower.contains("har waterfall") || lower.contains("http archive")) {
            let mode = (lower.contains("sanitize") || lower.contains("redact") || lower.contains("clean") || lower.contains("토큰 제거") || lower.contains("쿠키")) ? "sanitize"
                : (lower.contains("curl") || lower.contains(".sh") ? "curl"
                   : (lower.contains("csv") ? "csv" : (lower.contains("markdown") || lower.contains("report") || lower.contains("latency audit") ? "md" : "inspect")))
            return .auditOrSanitizeHARTrace(mode: mode)
        }

        // ICC Color Profile & CIE 1931 Gamut Lab (.icc / .icm)
        if fileCount > 0 && (lower.contains(".icc") || lower.contains(".icm") || lower.contains("icc profile") || lower.contains("cie 1931") || lower.contains("colorsync") || lower.contains("컬러 프로파일") || lower.contains("색역")) {
            let mode = (lower.contains("convert") || lower.contains("변환")) && hasImages ? "convert" : "extract"
            let pName = lower.contains("adobe") ? "adobeRGB" : (lower.contains("srgb") ? "srgb" : (lower.contains("2020") ? "rec2020" : (lower.contains("prophoto") || lower.contains("romm") ? "prophoto" : (lower.contains("cmyk") ? "cmyk" : "displayP3"))))
            return .inspectOrConvertICCProfile(mode: mode, targetProfileName: pName)
        }

        // Offline LaTeX Scientific & Math Paper Studio (.tex)
        if fileCount > 0 && (lower.contains("latex") || lower.contains(".tex") || lower.contains("레이텍")) {
            let targetFmt = lower.contains("pdf") ? "pdf" : (lower.contains("markdown") || lower.contains(".md") ? "md" : "tex")
            return .generateOrConvertLaTeX(targetFormat: targetFmt, titleHint: nil, promptTopic: prompt)
        }

        // RSS / Atom Podcast & Feed Publisher (.rss / .atom)
        if fileCount > 0 && (lower.contains(".rss") || lower.contains(".atom") || lower.contains("rss feed") || lower.contains("podcast feed") || lower.contains("rss / atom") || lower.contains("팟캐스트 피드") || lower.contains("rss 피드")) {
            let targetFmt = lower.contains("json") ? "json" : (lower.contains("markdown") || lower.contains("digest") || lower.contains(".md") ? "md" : (lower.contains("opml") ? "opml" : "rss"))
            return .buildOrParseRSSFeed(targetFormat: targetFmt, titleHint: nil, authorHint: nil, promptTopic: prompt)
        }

        // Watertight 3D-Printable STL Relief / Lithophane Sculptor (.stl)
        if hasImages && (lower.contains(".stl") || lower.contains("lithophane") || lower.contains("3d relief") || lower.contains("3d-printable") || lower.contains("heightmap mesh") || lower.contains("리소페인") || lower.contains("3d 부조") || lower.contains("3d 프린팅")) {
            let mode = (lower.contains("litho") || lower.contains("리소페인") || lower.contains("invert")) ? "lithophane" : "relief"
            let isolate = lower.contains("subject") || lower.contains("cutout") || lower.contains("누끼") || lower.contains("피사체")
            return .sculptImageTo3DSTL(mode: mode, widthMM: 80.0, maxDepthMM: 4.2, isolateSubject: isolate)
        }

        // Vision / NaturalLanguage + FoundationModels -> Interactive Concept Knowledge Graph (.html)
        if fileCount > 0 && (lower.contains("knowledge graph") || lower.contains("concept graph") || lower.contains("concept map") || lower.contains("지식 그래프") || lower.contains("개념 그래프") || lower.contains("개념도") || lower.contains("ナレッジグラフ") || lower.contains("知识图谱") || lower.contains("知識圖譜")) {
            return .generateInteractiveKnowledgeGraphHTML
        }

        // Vision / Speech + FoundationModels + AVSpeechSynthesizer -> Playable AI Audio Briefing (.m4a)
        if fileCount > 0 && (lower.contains("audio briefing") || lower.contains("spoken briefing") || lower.contains("podcast briefing") || lower.contains("오디오 브리핑") || lower.contains("음성 브리핑") || lower.contains("브리핑 오디오") || lower.contains("문서 듣기") || lower.contains("音声ブリーフィング") || lower.contains("音频简报") || lower.contains("音訊簡報")) {
            return .generateSpokenAudioBriefing
        }

        // Image Playground Style Remix
        if hasImages && (lower.contains("image playground") || lower.contains("이미지 플레이그라운드") || lower.contains("일러스트로 재창작") || lower.contains("애니메이션 스타일로 재창작") || lower.contains("style remix")) {
            let style = (lower.contains("anim") || lower.contains("애니") || lower.contains("3d"))
                ? "animation"
                : ((lower.contains("sketch") || lower.contains("스케치")) ? "sketch" : "illustration")
            return .generateImagePlaygroundArt(concept: prompt, style: style)
        }

        if lower.contains("srt") || lower.contains("자막") || lower.contains("subtitle") || lower.contains("caption") {
            return .generateSubtitlesSRT(languageCode: langCode)
        }
        if lower.contains("받아쓰") || lower.contains("전사") || lower.contains("transcrib") || lower.contains("speech to text") {
            return .transcribeSpeech(languageCode: langCode)
        }

        // OCR
        if lower.contains("ocr") || lower.contains("글자") || lower.contains("텍스트 추출") || lower.contains("extract text") || lower.contains("read text") {
            return .extractTextOCR(timestampSeconds: nil)
        }

        // PDF
        if lower.contains("pdf") {
            return .combineImagesToPDF(documentName: nil)
        }

        // Privacy / EXIF (inspect vs 1-click privacy shield vs scrub)
        if lower.contains("exif") || lower.contains("gps") || lower.contains("위치") || lower.contains("메타데이터") || lower.contains("metadata") || lower.contains("privacy") || lower.contains("개인정보") || lower.contains("촬영정보") || lower.contains("카메라") || lower.contains("안전공유") || lower.contains("안전 공유") {
            let wantsInspect = lower.contains("inspect") || lower.contains("show") || lower.contains("info") || lower.contains("details") || lower.contains("camera") || lower.contains("lens")
                || lower.contains("확인") || lower.contains("보여") || lower.contains("알려") || lower.contains("분석") || lower.contains("촬영정보") || lower.contains("카메라")
            let wantsStrip = lower.contains("strip") || lower.contains("scrub") || lower.contains("remove") || lower.contains("delete")
                || lower.contains("제거") || lower.contains("삭제") || lower.contains("지워")
            let wantsFullShield = lower.contains("shield") || lower.contains("safe") || lower.contains("privacy-safe") || lower.contains("안전")
                || ((lower.contains("face") || lower.contains("얼굴") || lower.contains("모자이크") || lower.contains("블러")) && (lower.contains("exif") || lower.contains("gps") || lower.contains("위치") || lower.contains("메타") || lower.contains("개인정보") || lower.contains("privacy")))
            if hasImages && wantsFullShield {
                let useMosaic = !(lower.contains("soft blur") || lower.contains("가우시안") || lower.contains("흐리게"))
                return .createPrivacySafeImages(mosaicFaces: useMosaic)
            }
            if hasImages && wantsInspect && !wantsStrip {
                return .inspectPhotoEXIF
            }
            return .stripMetadata(format: .jpeg)
        }

        // Image filters
        if hasImages && !hasVideos {
            if lower.contains("black and white") || lower.contains("grayscale") || lower.contains("monochrome") || lower.contains("흑백") {
                return .applyImageFilter(style: .mono)
            }
            if lower.contains("sepia") || lower.contains("세피아") {
                return .applyImageFilter(style: .sepia)
            }
            if lower.contains("vivid") || lower.contains("생생") || lower.contains("채도") {
                return .applyImageFilter(style: .vivid)
            }
            if lower.contains("warm") || lower.contains("따뜻") {
                return .applyImageFilter(style: .warm)
            }
            if lower.contains("separate subject") || lower.contains("individual subject") || lower.contains("each subject") || lower.contains("피사체 분리") || lower.contains("피사체 개별") || lower.contains("개별 분리") || lower.contains("개별 누끼") || lower.contains("오브젝트 분리") {
                return .separateImageSubjects
            }
            if lower.contains("trim margin") || lower.contains("whitespace") || lower.contains("여백 제거") || lower.contains("여백제거") || lower.contains("여백 자르") {
                return .trimImageMargins
            }
            if lower.contains("quality") || lower.contains("aesthetics") || lower.contains("사진 품질") || lower.contains("사진품질") || lower.contains("미적 점수") || lower.contains("구도 평가") {
                return .analyzePhotoQuality
            }
            if lower.contains("pro enhance") || lower.contains("auto-level") || lower.contains("프로 보정") || lower.contains("프로보정")
                || ((lower.contains("수평") || lower.contains("horizon") || lower.contains("level")) && (lower.contains("보정") || lower.contains("enhance") || lower.contains("색감") || lower.contains("선명"))) {
                return .proAutoEnhanceImages
            }
            if lower.contains("auto enhance") || lower.contains("enhance") || lower.contains("자동 보정") || lower.contains("자동보정") || lower.contains("보정") {
                return .proAutoEnhanceImages
            }
            if lower.contains("smart rename") || lower.contains("auto rename") || lower.contains("auto-rename")
                || lower.contains("스마트 이름") || lower.contains("촬영일")
                || (lower.contains("날짜") && (lower.contains("이름") || lower.contains("rename")))
                || (lower.contains("내용") && (lower.contains("이름") || lower.contains("파일명"))) {
                return .smartAutoRenameFiles
            }
            if lower.contains("blur") || lower.contains("블러") || lower.contains("흐리") {
                return .applyImageFilter(style: .blur)
            }
            if lower.contains("sharpen") || lower.contains("선명") {
                return .applyImageFilter(style: .sharpen)
            }
            if lower.contains("flip") || lower.contains("mirror") || lower.contains("반전") {
                return .rotateOrFlipImages(degrees: 0, flipHorizontal: true)
            }
            if lower.contains("rotate") || lower.contains("회전") {
                let deg: Int
                if lower.contains("180") { deg = 180 }
                else if lower.contains("270") || lower.contains("left") || lower.contains("왼쪽") || lower.contains("반시계") { deg = 270 }
                else { deg = 90 }
                return .rotateOrFlipImages(degrees: deg, flipHorizontal: false)
            }
        }

        // Smart crop
        if lower.contains("크롭") || lower.contains("crop") || lower.contains("16:9") || lower.contains("9:16") || lower.contains("1:1") || lower.contains("4:5") {
            let ratio: SmartCropAspectRatioChoice
            if lower.contains("16:9") || lower.contains("유튜브") { ratio = .landscape16x9 }
            else if lower.contains("9:16") || lower.contains("릴스") || lower.contains("쇼츠") || lower.contains("세로") { ratio = .portrait9x16 }
            else if lower.contains("4:5") || lower.contains("인스타") { ratio = .social4x5 }
            else if lower.contains("4:3") { ratio = .classic4x3 }
            else { ratio = .square1x1 }
            return .smartCrop(aspectRatio: ratio, format: .jpeg)
        }

        // Resize / optimize images
        if hasImages && !hasVideos && (lower.contains("resize") || lower.contains("리사이즈") || lower.contains("optimize") || lower.contains("최적화")) {
            let res: MediaResolutionChoice
            if lower.contains("4k") || lower.contains("2160") { res = .uhd4K }
            else if lower.contains("1440") { res = .qhd1440p }
            else if lower.contains("720") { res = .hd720p }
            else if lower.contains("480") { res = .sd480p }
            else { res = .fhd1080p }

            let fmt: ImageOutputFormatChoice
            if lower.contains("png") { fmt = .png }
            else if lower.contains("jpg") || lower.contains("jpeg") { fmt = .jpeg }
            else if lower.contains("heic") { fmt = .heic }
            else if lower.contains("avif") { fmt = .avif }
            else { fmt = .webp }
            return .resizeImages(resolution: res, format: fmt, quality: .high)
        }

        // Best thumbnail / frames
        if lower.contains("최적 썸네일") || lower.contains("best thumbnail") || lower.contains("sharpest") || lower.contains("썸네일") || lower.contains("thumbnail") || lower.contains("frames") {
            if let count = firstInteger(in: lower), count >= 2, count <= 12 {
                return .extractMultipleFrames(count: count, format: .png)
            }
            return .pickBestThumbnail(format: .png)
        }

        // Merge videos
        if lower.contains("병합") || lower.contains("합치") || lower.contains("merge") || lower.contains("join") || lower.contains("stitch") {
            if hasVideos && fileCount >= 2 { return .mergeVideoClips }
        }

        // Video speed
        if lower.contains("배속") || lower.contains("슬로우") || lower.contains("타임랩스") || lower.contains("slow") || lower.contains("speed") || lower.contains("timelapse") {
            if lower.contains("0.25") { return .changeVideoSpeed(speed: .x0_25) }
            if lower.contains("0.5") || lower.contains("슬로우") || lower.contains("slow") { return .changeVideoSpeed(speed: .x0_5) }
            if lower.contains("1.5") { return .changeVideoSpeed(speed: .x1_5) }
            if lower.contains("3배") || lower.contains("3x") { return .changeVideoSpeed(speed: .x3_0) }
            if lower.contains("4배") || lower.contains("4x") { return .changeVideoSpeed(speed: .x4_0) }
            return .changeVideoSpeed(speed: .x2_0)
        }

        // Trim video
        if lower.contains("구간") || lower.contains("trim") || lower.contains("cut") {
            let nums = allDoubles(in: lower)
            if nums.count >= 2 {
                return .trimVideo(startSeconds: nums[0], endSeconds: max(nums[0] + 0.5, nums[1]))
            }
            if nums.count == 1 {
                return .trimVideo(startSeconds: 0, endSeconds: max(1.0, nums[0]))
            }
            return .trimVideo(startSeconds: 0, endSeconds: 10)
        }

        // Compress under target MB
        if lower.contains("mb") || lower.contains("메가") || lower.contains("디스코드") || lower.contains("discord") {
            let mb = allDoubles(in: lower).first ?? 10.0
            if hasVideos { return .compressVideoToTargetSize(targetMB: max(1.0, min(mb, 4096.0))) }
        }

        // Podcast preset
        if lower.contains("podcast") || lower.contains("팟캐스트") {
            return .applyPreset(preset: .podcastVoice)
        }

        // GIF
        if lower.contains("움짤") || lower.contains("gif") {
            if hasVideos { return .createGIF(resolution: .hd720p, fps: .fps15, speed: .x1_5) }
        }

        // Lossless remux
        if lower.contains("리먹스") || lower.contains("remux") || lower.contains("무손실") || lower.contains("재인코딩 없이") || lower.contains("without re-encoding") {
            if hasVideos {
                let container: RemuxContainerChoice = lower.contains("mov") ? .mov : (lower.contains("mkv") ? .mkv : .mp4)
                return .remuxVideo(container: container)
            }
        }

        // Extract audio / audio conversion
        if lower.contains("오디오 추출") || lower.contains("소리만") || lower.contains("음성만") || lower.contains("음원")
            || (lower.contains("extract") && (lower.contains("audio") || lower.contains("sound") || lower.contains("mp3") || lower.contains("m4a") || lower.contains("wav") || lower.contains("flac"))) {
            let fmt: AudioOutputFormatChoice = lower.contains("flac") ? .flac
                : (lower.contains("wav") ? .wav
                    : (lower.contains("mp3") ? .mp3
                        : (lower.contains("opus") ? .opus : .m4a)))
            return .extractAudio(format: fmt)
        }

        // Inspect
        if lower.contains("분석") || lower.contains("정보") || lower.contains("inspect") || lower.contains("코덱") || (lower.contains("용량") && !lower.contains("줄")) {
            return .inspectBatch
        }

        let bucketCount = (hasVideos ? 1 : 0) + (hasImages ? 1 : 0) + (hasAudio ? 1 : 0)
        if bucketCount >= 2 {
            let vFmt: VideoOutputFormatChoice = lower.contains("mov") ? .mov : (lower.contains("mkv") ? .mkv : .mp4)
            let iFmt: ImageOutputFormatChoice = lower.contains("png") ? .png : (lower.contains("jpg") || lower.contains("jpeg") ? .jpeg : .webp)
            let aFmt: AudioOutputFormatChoice = lower.contains("mp3") ? .mp3 : (lower.contains("flac") ? .flac : (lower.contains("wav") ? .wav : .m4a))
            return .convertMixedBatch(videoFormat: vFmt, imageFormat: iFmt, audioFormat: aFmt)
        }
        return .smartConvert
    }


    private nonisolated static func detectLanguageCode(in lower: String) -> String? {
        if lower.contains("한국어") || lower.contains("korean") { return "ko-KR" }
        if lower.contains("영어") || lower.contains("english") { return "en-US" }
        if lower.contains("일본어") || lower.contains("japanese") { return "ja-JP" }
        if lower.contains("중국어") || lower.contains("chinese") { return "zh-CN" }
        return nil
    }

    private nonisolated static func detectAnyFormatToken(in lower: String) -> String? {
        let tokens = ["mp4", "mov", "mkv", "webm", "gif", "webp", "png", "jpeg", "jpg", "heic", "avif", "mp3", "m4a", "flac", "wav", "opus"]
        return tokens.first { lower.contains($0) }
    }


    private nonisolated static func firstInteger(in text: String) -> Int? {
        let digits = text.split { !$0.isNumber }
        return digits.first.flatMap { Int($0) }
    }

    private nonisolated static func allDoubles(in text: String) -> [Double] {
        var results: [Double] = []
        var current = ""
        for ch in text {
            if ch.isNumber || ch == "." {
                current.append(ch)
            } else if !current.isEmpty {
                if let val = Double(current) { results.append(val) }
                current = ""
            }
        }
        if !current.isEmpty, let val = Double(current) { results.append(val) }
        return results
    }
    private nonisolated static func extractQuotedText(in text: String) -> String? {
        for quote in ["\"", "'", "“", "‘"] {
            if let start = text.range(of: quote) {
                let remainder = text[start.upperBound...]
                let close = quote == "“" ? "”" : (quote == "‘" ? "’" : quote)
                if let end = remainder.range(of: close) {
                    let candidate = String(remainder[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty { return candidate }
                }
            }
        }
        return nil
    }
}

// MARK: - Bilingual Dubeolsik <-> QWERTY Keyboard Layout Converter

/// Lightweight on-device converter for Korean Dubeolsik <-> English QWERTY input-source mistypes
/// (e.g. "dkqcnr" -> "압축", "qorhswp" -> "배경제", "wkakr" -> "자막", "ㅔㅇㄹ" -> "pdf", "ㅡㅔ4" -> "mp4").
private nonisolated enum StudioKeyboardLayoutConverter {
    private static let asciiToJamo: [Character: Character] = [
        "r": "ㄱ", "R": "ㄲ", "s": "ㄴ", "e": "ㄷ", "E": "ㄸ", "f": "ㄹ", "a": "ㅁ",
        "q": "ㅂ", "Q": "ㅃ", "t": "ㅅ", "T": "ㅆ", "d": "ㅇ", "w": "ㅈ", "W": "ㅉ",
        "c": "ㅊ", "z": "ㅋ", "x": "ㅌ", "v": "ㅍ", "g": "ㅎ",
        "k": "ㅏ", "o": "ㅐ", "i": "ㅑ", "O": "ㅒ", "j": "ㅓ", "p": "ㅔ", "u": "ㅕ",
        "P": "ㅖ", "h": "ㅗ", "y": "ㅛ", "n": "ㅜ", "b": "ㅠ", "m": "ㅡ", "l": "ㅣ"
    ]

    private static let choseong: [Character] = [
        "ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ", "ㅃ",
        "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"
    ]
    private static let jungseong: [Character] = [
        "ㅏ", "ㅐ", "ㅑ", "ㅒ", "ㅓ", "ㅔ", "ㅕ", "ㅖ", "ㅗ", "ㅘ",
        "ㅙ", "ㅚ", "ㅛ", "ㅜ", "ㅝ", "ㅞ", "ㅟ", "ㅠ", "ㅡ", "ㅢ", "ㅣ"
    ]
    private static let jongseong: [Character] = [
        "\0", "ㄱ", "ㄲ", "ㄳ", "ㄴ", "ㄵ", "ㄶ", "ㄷ", "ㄹ", "ㄺ",
        "ㄻ", "ㄼ", "ㄽ", "ㄾ", "ㄿ", "ㅀ", "ㅁ", "ㅂ", "ㅄ", "ㅅ",
        "ㅆ", "ㅇ", "ㅈ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"
    ]

    private static let compoundVowel: [String: Character] = [
        "ㅗㅏ": "ㅘ", "ㅗㅐ": "ㅙ", "ㅗㅣ": "ㅚ",
        "ㅜㅓ": "ㅝ", "ㅜㅔ": "ㅞ", "ㅜㅣ": "ㅟ",
        "ㅡㅣ": "ㅢ"
    ]
    private static let compoundJong: [String: Character] = [
        "ㄱㅅ": "ㄳ", "ㄴㅈ": "ㄵ", "ㄴㅎ": "ㄶ",
        "ㄹㄱ": "ㄺ", "ㄹㅁ": "ㄻ", "ㄹㅂ": "ㄼ", "ㄹㅅ": "ㄽ", "ㄹㅌ": "ㄾ", "ㄹㅍ": "ㄿ", "ㄹㅎ": "ㅀ",
        "ㅂㅅ": "ㅄ"
    ]
    private static let splitCompoundJong: [Character: (Character, Character)] = [
        "ㄳ": ("ㄱ", "ㅅ"), "ㄵ": ("ㄴ", "ㅈ"), "ㄶ": ("ㄴ", "ㅎ"),
        "ㄺ": ("ㄹ", "ㄱ"), "ㄻ": ("ㄹ", "ㅁ"), "ㄼ": ("ㄹ", "ㅂ"), "ㄽ": ("ㄹ", "ㅅ"),
        "ㄾ": ("ㄹ", "ㅌ"), "ㄿ": ("ㄹ", "ㅍ"), "ㅀ": ("ㄹ", "ㅎ"), "ㅄ": ("ㅂ", "ㅅ")
    ]

    private static let jamoToASCII: [Character: String] = [
        "ㄱ": "r", "ㄲ": "R", "ㄳ": "rt", "ㄴ": "s", "ㄵ": "sw", "ㄶ": "sg",
        "ㄷ": "e", "ㄸ": "E", "ㄹ": "f", "ㄺ": "fr", "ㄻ": "fa", "ㄼ": "fq",
        "ㄽ": "ft", "ㄾ": "fx", "ㄿ": "fv", "ㅀ": "fg", "ㅁ": "a", "ㅂ": "q",
        "ㅃ": "Q", "ㅄ": "qt", "ㅅ": "t", "ㅆ": "T", "ㅇ": "d", "ㅈ": "w",
        "ㅉ": "W", "ㅊ": "c", "ㅋ": "z", "ㅌ": "x", "ㅍ": "v", "ㅎ": "g",
        "ㅏ": "k", "ㅐ": "o", "ㅑ": "i", "ㅒ": "O", "ㅓ": "j", "ㅔ": "p",
        "ㅕ": "u", "ㅖ": "P", "ㅗ": "h", "ㅘ": "hk", "ㅙ": "ho", "ㅚ": "hl",
        "ㅛ": "y", "ㅜ": "n", "ㅝ": "nj", "ㅞ": "np", "ㅟ": "nl", "ㅠ": "b",
        "ㅡ": "m", "ㅢ": "ml", "ㅣ": "l"
    ]

    static func asciiToHangul(_ input: String) -> String {
        var output = ""
        var cho: Int? = nil
        var jung: Int? = nil
        var jong: Int = 0

        func flush() {
            if let c = cho, let j = jung {
                let code = 0xAC00 + (c * 21 + j) * 28 + jong
                if let scalar = UnicodeScalar(code) {
                    output.append(Character(scalar))
                }
            } else if let c = cho {
                output.append(choseong[c])
            } else if let j = jung {
                output.append(jungseong[j])
            }
            cho = nil
            jung = nil
            jong = 0
        }

        for ch in input {
            let mapped = asciiToJamo[ch] ?? asciiToJamo[Character(ch.lowercased())]
            guard let jamo = mapped else {
                flush()
                output.append(ch)
                continue
            }

            if let vIdx = jungseong.firstIndex(of: jamo) {
                if cho != nil && jung == nil {
                    jung = vIdx
                } else if let currentJung = jung, jong == 0 {
                    let key = "\(jungseong[currentJung])\(jamo)"
                    if let combined = compoundVowel[key], let combinedIdx = jungseong.firstIndex(of: combined) {
                        jung = combinedIdx
                    } else {
                        flush()
                        jung = vIdx
                    }
                } else if cho != nil && jung != nil && jong > 0 {
                    let currentJongChar = jongseong[jong]
                    if let (first, second) = splitCompoundJong[currentJongChar],
                       let firstJongIdx = jongseong.firstIndex(of: first),
                       let nextChoIdx = choseong.firstIndex(of: second) {
                        jong = firstJongIdx
                        flush()
                        cho = nextChoIdx
                        jung = vIdx
                    } else if let nextChoIdx = choseong.firstIndex(of: currentJongChar) {
                        jong = 0
                        flush()
                        cho = nextChoIdx
                        jung = vIdx
                    } else {
                        flush()
                        jung = vIdx
                    }
                } else {
                    flush()
                    jung = vIdx
                }
            } else if let cIdx = choseong.firstIndex(of: jamo) {
                if cho == nil && jung == nil {
                    cho = cIdx
                } else if cho != nil && jung == nil {
                    flush()
                    cho = cIdx
                } else if cho != nil && jung != nil && jong == 0 {
                    if let jIdx = jongseong.firstIndex(of: jamo) {
                        jong = jIdx
                    } else {
                        flush()
                        cho = cIdx
                    }
                } else if cho != nil && jung != nil && jong > 0 {
                    let key = "\(jongseong[jong])\(jamo)"
                    if let combined = compoundJong[key], let combinedIdx = jongseong.firstIndex(of: combined) {
                        jong = combinedIdx
                    } else {
                        flush()
                        cho = cIdx
                    }
                } else {
                    flush()
                    cho = cIdx
                }
            } else {
                flush()
                output.append(ch)
            }
        }
        flush()
        return output
    }

    static func hangulToASCII(_ input: String) -> String {
        var result = ""
        for ch in input {
            if let ascii = jamoToASCII[ch] {
                result.append(ascii)
                continue
            }
            if let scalar = ch.unicodeScalars.first, scalar.value >= 0xAC00 && scalar.value <= 0xD7A3 {
                let base = Int(scalar.value - 0xAC00)
                let c = base / 588
                let j = (base % 588) / 28
                let k = base % 28
                if let s = jamoToASCII[choseong[c]] { result.append(s) }
                if let s = jamoToASCII[jungseong[j]] { result.append(s) }
                if k > 0, let s = jamoToASCII[jongseong[k]] { result.append(s) }
                continue
            }
            result.append(ch)
        }
        return result.lowercased()
    }
}
