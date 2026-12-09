import Foundation
import Testing

@Suite("StudioArchitectureRegression")
struct StudioRegressionTests {
    private static var repoRoot: URL {
        URL(filePath: #filePath, directoryHint: .notDirectory)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static var viewModelsDir: URL {
        repoRoot.appending(path: "MyConverter/MyConverter/ViewModels", directoryHint: .isDirectory)
    }

    private static var intentsDir: URL {
        repoRoot.appending(path: "MyConverter/MyConverter/Intents", directoryHint: .isDirectory)
    }

    private static var skillMarkdownURL: URL {
        repoRoot.appending(
            path: "MyConverter/SiriAISkills/Skills.skillsbundle/Skills/studio-autonomous-agent/SKILL.md",
            directoryHint: .notDirectory
        )
    }

    private static func readText(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    @Test
    func studioUsesZeroPrivateCloudComputeModelReferences() throws {
        let fm = FileManager.default
        let studioViewsDir = Self.repoRoot.appending(path: "MyConverter/MyConverter/Views/Studio", directoryHint: .isDirectory)
        let directories = [Self.viewModelsDir, Self.intentsDir, studioViewsDir]
        let forbiddenIdentifiers = ["PrivateCloudComputeModel", "PrivateCloudComputeLanguageModel"]
        for dir in directories {
            let urls = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "swift" }
            for url in urls {
                let text = try Self.readText(url)
                for forbidden in forbiddenIdentifiers {
                    #expect(
                        !text.contains(forbidden),
                        "Found forbidden \(forbidden) reference in \(url.lastPathComponent)"
                    )
                }
            }
        }
    }

    @Test
    func allStudioMediaDomainsAreRegisteredAndMounted() throws {
        let registryText = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let agentText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgent.swift"))

        let domainBlockRange = try #require(registryText.range(of: "nonisolated enum StudioMediaDomain"))
        let afterDomain = registryText[domainBlockRange.lowerBound...]
        let endOfDomain = try #require(afterDomain.range(of: "\n}\n"))
        let domainBody = String(afterDomain[..<endOfDomain.lowerBound])

        let regex = try Regex(#"case\s+([A-Za-z0-9_]+)"#)
        let domains = domainBody.matches(of: regex).map { String($0.output[1].substring ?? "") }

        #expect(domains.count == 22)
        for requiredNewDomain in [
            "mediaTranscode",
            "mediaInspect",
            "videoEnhance",
            "mediaAILab",
            "designAndMotionLab",
            "devAndDataLab",
            "knowledgeAndResearchLab",
            "templatesAndUtilities"
        ] {
            #expect(domains.contains(requiredNewDomain), "Missing domain \(requiredNewDomain)")
        }

        for domain in domains {
            #expect(
                registryText.contains("domain: .\(domain)"),
                "StudioCapabilityRegistry.descriptors is missing .\(domain)"
            )
            #expect(
                agentText.contains("case .\(domain):"),
                "StudioAgentRunner.buildDomainTools is missing .\(domain)"
            )
        }
    }

    @Test
    func allStudioResolvedActionsAreExposedWithZeroLegacyDuplicates() throws {
        let actionText = try Self.readText(Self.viewModelsDir.appending(path: "StudioResolvedAction.swift"))
        let toolsText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        let agentText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgent.swift"))
        let registryText = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let combinedAgentTools = toolsText + "\n" + agentText + "\n" + registryText

        let enumStart = try #require(actionText.range(of: "nonisolated enum StudioResolvedAction: Sendable"))
        let afterEnum = actionText[enumStart.lowerBound...]
        let enumEnd = try #require(afterEnum.range(of: "nonisolated var requiresInputFiles: Bool"))
        let enumBody = String(afterEnum[..<enumEnd.lowerBound])

        let regex = try Regex(#"(?m)^\s*case\s+([A-Za-z0-9_]+)"#)
        let actions = enumBody.matches(of: regex).map { String($0.output[1].substring ?? "") }

        #expect(actions.count == 464)

        for removedLegacy in [
            "convertStructuredData",
            "shiftSubtitleTiming",
            "stripSubtitleTimestamps",
            "compareTextDocuments",
            "smartConvert"
        ] {
            #expect(!actions.contains(removedLegacy), "Superseded legacy action \(removedLegacy) should remain removed")
        }

        for action in actions {
            #expect(
                combinedAgentTools.contains(".\(action)"),
                "StudioResolvedAction.\(action) is not exposed by any FoundationModels.Tool"
            )
        }
    }

    @Test
    func studioAgentToolsDefinesAll29ToolsWithLeanDescriptionsAndParity() throws {
        let toolsText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        let structRegex = try Regex(#"(?m)^nonisolated struct (Studio[A-Za-z0-9_]+Tool): Tool"#)
        let toolStructs = toolsText.matches(of: structRegex).map { String($0.output[1].substring ?? "") }
        #expect(toolStructs.count == 29)

        // Verify every Tool.name in StudioAgentTools.swift is registered in StudioCapabilityRegistry.swift
        let registrySyncText = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let nameRegex = try Regex(#"let name = "([A-Za-z0-9_]+)""#)
        let declaredToolNames = toolsText.matches(of: nameRegex).map { String($0.output[1].substring ?? "") }
        #expect(declaredToolNames.count == 29)
        for toolName in declaredToolNames {
            #expect(
                registrySyncText.contains("\"\(toolName)\""),
                "Tool '\(toolName)' in StudioAgentTools.swift is missing from StudioCapabilityRegistry.swift"
            )
        }

        // Ensure every single-line tool description stays lean for 4K on-device context windows
        let descRegex = try Regex(#"(?m)^\s*let description = "([^"]+)""#)
        for match in toolsText.matches(of: descRegex) {
            let desc = String(match.output[1].substring ?? "")
            #expect(desc.count <= 280, "Tool description exceeded 280-char 4K budget (\(desc.count) chars): \(desc.prefix(60))")
        }

        // Verify every advertised .anyOf operation in @Guide is handled in call(arguments:) or StudioAgentContext
        let registryText = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let blocks = toolsText.components(separatedBy: "\nnonisolated struct Studio")
        let anyOfRegex = try Regex(#"\.anyOf\(\[([^\]]+)\]\)\)\s*\n\s*var operation: String"#)
        let litRegex = try Regex(#""([A-Za-z0-9_]+)""#)
        for block in blocks.dropFirst() {
            guard let anyOfMatch = block.firstMatch(of: anyOfRegex) else { continue }
            let listText = String(anyOfMatch.output[1].substring ?? "")
            let advertised = listText.matches(of: litRegex).map { String($0.output[1].substring ?? "") }
            guard let callRange = block.range(of: "func call(arguments: Arguments)") else { continue }
            let callBody = String(block[callRange.lowerBound...])
            let hasDefaultFallback = callBody.contains("default:")
            for op in advertised {
                let explicitlyHandled = callBody.contains("\"\(op)\"") || registryText.contains("\"\(op)\"")
                #expect(
                    explicitlyHandled || hasDefaultFallback,
                    "Operation '\(op)' in @Guide(.anyOf) is neither explicitly matched nor covered by default:"
                )
            }
        }
    }

    @Test
    func dynamicProfileAdaptsSlotsAndHistoryFor4KAnd8KBudgets() throws {
        let agentText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgent.swift"))
        let profileText = try Self.readText(Self.viewModelsDir.appending(path: "StudioDynamicProfile.swift"))
        let toolsText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        let registryText = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let workspaceText = try Self.readText(Self.viewModelsDir.appending(path: "StudioWorkspaceModel.swift"))

        #expect(agentText.contains("let budget = StudioOnDeviceBudget(contextTokens: contextWindowTokens)"))
        #expect(agentText.contains("let maxTier2Tools = budget.maxTier2Tools"))
        #expect(agentText.contains("let maxActiveDomains = budget.maxActiveDomains"))
        #expect(agentText.contains("let snapshot = await context.continuationSnapshot()"))
        #expect(agentText.contains("initialActiveDomains: snapshot.pendingDomains"))
        #expect(agentText.contains("initialPlannedStepLabels: snapshot.completedStepLabels"))
        #expect(agentText.contains("usePreviousOutputsInitially: Bool = false"))
        #expect(agentText.contains("compactHistoryMaxChars: budget.compactHistoryMaxChars"))
        #expect(agentText.contains("streamFinalText(from: session"))
        #expect(agentText.contains("attachedExtensions: [String] = []"))
        #expect(agentText.contains("resetTransientFailureState()"))
        #expect(agentText.contains("registeredToolCatalogSnapshot()"))
        #expect(agentText.contains("parameterSchemaSignature: String"))
        #expect(agentText.contains("CGPDFDocument(url as CFURL)"))
        #expect(profileText.contains("let maxActiveDomains: Int"))
        #expect(profileText.contains("friendlyToolStepName(toolName:"))
        #expect(profileText.contains(#"toolCall.toolName == "manageWorkspaceFiles""#))
        #expect(profileText.contains(".maximumResponseTokens("))
        #expect(profileText.contains("hadPriorRecoverableFailure"))
        #expect(profileText.contains("model.capabilities.contains(.toolCalling)"))
        #expect(profileText.contains("if labels.last == failedLabel"))
        #expect(profileText.contains("let wasInvalidDomain = await context.consumeRecoverableFailureFlag()"))
        #expect(profileText.contains("if clarificationAsked.wrappedValue"))
        #expect(profileText.contains("StudioCapabilityRegistry.stepDisplayName(forToolName:"))
        #expect(profileText.contains("studioPendingDomainQueue"))
        #expect(profileText.contains("studioDidSeedInitialDomains"))
        #expect(profileText.contains("var initialActiveDomains: [StudioMediaDomain] = []"))
        #expect(profileText.contains("var initialPendingDomains: [StudioMediaDomain] = []"))
        #expect(profileText.contains("var initialPlannedStepLabels: [String] = []"))
        #expect(profileText.contains("prioritizedActiveDomains(for:"))
        #expect(profileText.contains("StudioCapabilityRegistry.compactDomainHint(for:)"))
        #expect(profileText.contains("StudioCapabilityRegistry.domain(forToolName: toolCall.toolName)"))
        #expect(profileText.contains(".toolCallingMode((supportsTools && !expandedTools.isEmpty) ? .allowed : .disallowed)"))
        #expect(profileText.contains(".toolCallingMode((supportsTools && !mountedTier1Tools.isEmpty) ? .allowed : .disallowed)"))
        #expect(agentText.contains("reasoningLevel: .deep"))
        #expect(toolsText.contains("let maxActiveDomains: Int"))
        #expect(toolsText.contains("studioPendingDomainQueue"))
        #expect(toolsText.contains("updateMirroredPendingDomains"))
        #expect(toolsText.contains("useAllProducedOutputs"))
        #expect(toolsText.contains("markRecoverableToolFailure"))
        #expect(registryText.contains("func domain(forToolName toolName: String) -> StudioMediaDomain?"))
        #expect(registryText.contains("private func beginSerializedToolAction() async"))
        #expect(registryText.contains("func continuationSnapshot()"))
        #expect(registryText.contains("completedStepLabels: [String]"))
        #expect(registryText.contains("case \"useAllProducedOutputs\":"))
        #expect(registryText.contains("func updateMirroredPendingDomains("))
        #expect(workspaceText.contains("func runPrompt(preserveContext: Bool = false)"))
        #expect(workspaceText.contains("runPrompt(preserveContext: true)"))
        #expect(registryText.contains("func compactDomainHint(for domain: StudioMediaDomain) -> String"))
        #expect(registryText.contains("isTranscodableMediaFilename"))
        #expect(registryText.contains("static let capabilityFingerprint: String"))
        #expect(registryText.contains("StudioAgentRunner.registeredToolCatalogSnapshot()"))
        #expect(registryText.contains("mix(liveTool.parameterSchemaSignature)"))
        #expect(registryText.contains("liveToolsByDomain"))
        #expect(registryText.contains("let toolNames: [String]"))
        #expect(registryText.contains("stepDisplayNamesByToolName"))
        #expect(!registryText.contains("agentCatalogSummary"))
        #expect(!registryText.contains("suggestionCapabilityLine"))
        #expect(registryText.contains("extractLiveSchemaProperties(from:"))
        #expect(registryText.contains("hasTranscodableMedia: Bool? = nil"))
        #expect(registryText.contains("func markRecoverableToolFailure"))
        #expect(registryText.contains("func resetTransientFailureState()"))
        #expect(workspaceText.contains("let outputClassified = StudioCapabilityRegistry.classifyExtensions(outputExtsRaw)"))
        #expect(workspaceText.contains("StudioCapabilityRegistry.capabilityFingerprint"))
        #expect(workspaceText.contains("let workspaceSig ="))
        #expect(workspaceText.contains("guard !isRunning, !urls.isEmpty else { return }"))
        #expect(workspaceText.contains("attachedExtensions: attachedExtsSnapshot"))
        #expect(workspaceText.contains("lastExecutedPrompt = prompt"))
        #expect(workspaceText.contains("lastExecutedPrompt = nil"))
        #expect(workspaceText.contains("liveSuggestionTask?.cancel()"))
        #expect(workspaceText.contains("isRefreshingSuggestions"))
        #expect(workspaceText.contains("preserveExisting: true"))
        #expect(workspaceText.contains("shouldShowLiveTypingIndicator"))
        #expect(workspaceText.contains("\"StudioClipboard\""))
    }

    @Test
    func studioEngineSafetyAndAutocompleteGuardsRemainIntact() throws {
        let enginesText = try Self.readText(Self.viewModelsDir.appending(path: "StudioNativeEngines.swift"))
        let workspaceText = try Self.readText(Self.viewModelsDir.appending(path: "StudioWorkspaceModel.swift"))

        #expect(enginesText.contains("request.pixelFormat == nil"))
        #expect(enginesText.contains(#"case "m4r", "3gp":"#))
        #expect(enginesText.contains("aiLiveTypingSuggestions") == false)
        #expect(workspaceText.contains("aiLiveTypingSuggestions = []"))
    }

    @Test
    func siriSkillBundleIsSyncedWithAllNewTier2Domains() throws {
        let skillText = try Self.readText(Self.skillMarkdownURL)
        #expect(skillText.contains("DynamicProfile"))
        #expect(skillText.contains("22 Domains"))
        for domain in [
            "mediaTranscode",
            "mediaInspect",
            "videoEnhance",
            "mediaAILab",
            "designAndMotionLab",
            "devAndDataLab",
            "knowledgeAndResearchLab",
            "templatesAndUtilities"
        ] {
            #expect(skillText.contains(domain), "SKILL.md missing Tier-2 domain \(domain)")
        }
    }

    @Test
    func liveToolCatalogSyncAndZeroStaleLegacyToolNames() throws {
        let registryText = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let agentText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgent.swift"))
        let workspaceText = try Self.readText(Self.viewModelsDir.appending(path: "StudioWorkspaceModel.swift"))
        let intentsText = try Self.readText(Self.intentsDir.appending(path: "SiriStudioAgentIntents.swift"))
        let skillText = try Self.readText(Self.skillMarkdownURL)

        // Single-source-of-truth live tool catalog synchronization & per-tool fair budgeting
        #expect(registryText.contains("static let liveToolCatalogSnapshot"))
        #expect(registryText.contains("let activeLiveDomains = Set(liveToolCatalogSnapshot.compactMap(\\.domain))"))
        #expect(registryText.contains("guard !liveForDescriptor.isEmpty else { continue }"))
        #expect(registryText.contains("compactToolDescriptionForConstrainedContext("))
        #expect(registryText.contains("maxCharsPerToolOverride: Int? = nil"))
        #expect(registryText.contains("func formatLiveTool("))
        #expect(registryText.contains("extractLiveSchemaOperations(from:"))
        #expect(registryText.contains(#""operation", "preset", "outputExtension""#))
        #expect(registryText.contains(#""outputFormat", "audioFormat", "containerFormat", "filterStyle", "aspectRatio""#))
        #expect(registryText.contains("unlistedLiveDomains"))
        #expect(registryText.contains("JSONSerialization.jsonObject(with: data)"))
        #expect(registryText.contains("let anchorRanges = anchorCandidates.compactMap"))
        #expect(registryText.contains("formatLiveToolLine("))
        #expect(registryText.contains("humanizedToolName"))
        #expect(agentText.contains("nonisolated static func makeLocalSession("))
        #expect(agentText.contains("private nonisolated static func coreCatalogTools(context: StudioAgentContext)"))
        #expect(agentText.contains("private nonisolated static func fitCapabilitiesSummaryToContextBudget("))
        #expect(agentText.contains("StudioOnDeviceModelProvider.makeLocalSession(instructions: instructions)"))
        #expect(agentText.contains("encoder.outputFormatting = [.sortedKeys]"))
        #expect(agentText.contains("precomputedRichFileContext: String? = nil"))
        #expect(agentText.contains("let agentOptions = GenerationOptions()"))
        #expect(workspaceText.contains("lastInitialSuggestionsFingerprint"))
        #expect(workspaceText.contains("enhancePromptTask"))
        #expect(workspaceText.contains("probedFilePaths"))
        #expect(workspaceText.contains("precomputedRichFileContext: cachedRichContext"))
        #expect(workspaceText.contains("initialSuggestionTask == nil, signalProbeTask == nil"))
        #expect(workspaceText.contains("if let self, !Task.isCancelled, self.activePromptQuery.lowercased() == normalizedKey"))
        #expect(workspaceText.contains("if !self.activePromptQuery.isEmpty && !self.isRunning"))

        #expect(registryText.contains("describedCoreToolNames"))
        #expect(registryText.contains("func estimatedSchemaTokens(forToolName"))
        #expect(registryText.contains("for key in properties.keys.sorted() where !anchorSet.contains(key)"))
        #expect(registryText.contains("StudioActivateToolkitTool(context: probeContext"))
        #expect(registryText.contains("suggest only file-free creation workflows from the live tools listed above"))
        #expect(registryText.contains("node[\"anyOf\"] as? [[String: Any]]"))
        #expect(registryText.contains("node[\"oneOf\"] as? [[String: Any]]"))
        #expect(registryText.contains("node[\"const\"] as? String"))
        #expect(agentText.contains("maxTier2ToolSchemaTokens:"))
        #expect(agentText.contains("permissiveLocalLanguageModel: any LanguageModel"))
        #expect(agentText.contains("makePermissiveLocalSession("))
        #expect(agentText.contains("supportsGuidedGeneration: Bool"))
        #expect(agentText.contains("stripWrappingQuotesAndBullets("))
        #expect(agentText.contains("isGuardrailOrRefusalError("))
        #expect(agentText.contains("isNonRetryableModelError("))
        #expect(agentText.contains("as? LanguageModelError"))
        #expect(agentText.contains("as? SystemLanguageModel.Error"))
        #expect(workspaceText.contains("StudioAgentRunner.stripWrappingQuotesAndBullets("))
        #expect(workspaceText.contains("if cacheKey == liveTypingQueryKey && !aiLiveTypingSuggestions.isEmpty"))

        let profileText = try Self.readText(Self.viewModelsDir.appending(path: "StudioDynamicProfile.swift"))
        #expect(profileText.contains("awaitingMountedToolExecution.wrappedValue = !failed && state.fileCount > 0 && (toolCallCount.wrappedValue == 0 || !pendingDomainQueue.wrappedValue.isEmpty)"))
        #expect(profileText.contains("let maxTier2ToolSchemaTokens: Int"))
        #expect(profileText.contains("addIfFitsBudget("))
        #expect(profileText.contains("let swapBudgetExhausted ="))
        #expect(profileText.contains("let workspaceBudgetExhausted ="))

        let enginesText = try Self.readText(Self.viewModelsDir.appending(path: "StudioNativeEngines.swift"))
        #expect(enginesText.contains(#"return canSafelyCopyAudioStream ? "copy" : "aac_at""#))
        #expect(enginesText.contains(#"case "webm":"#))
        #expect(enginesText.contains(#"if vc == "h264_videotoolbox" && pix == "p010le""#))
        #expect(enginesText.contains(#"else if vc == "libvpx-vp9""#))
        #expect(enginesText.contains(#"else if vc == "libsvtav1""#))

        let toolsText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        #expect(toolsText.contains("GenerationSchema(root: root, dependencies: [])"))
        #expect(!toolsText.contains("GenerationSchema(root: root, dependencies: [domainChoiceSchema])"))
        #expect(toolsText.contains("let returnToCore: Bool?"))
        #expect(toolsText.contains("if arguments.returnToCore == true"))
        #expect(profileText.contains("returnToCore: true"))
        #expect(agentText.contains("let candidateCaps: [Int?] = [nil, 120, 88, 60, 44]"))
        #expect(agentText.contains("tailored for file-free creation using ONLY the live tools listed below"))
        #expect(agentText.contains("GenerableFileFreeInitialPrompts"))
        #expect(registryText.contains("Array(missingTokens.prefix(headCount)) + Array(missingTokens.suffix(tailCount))"))

        let modernEnginesText = try Self.readText(Self.viewModelsDir.appending(path: "StudioModernAppleEngines.swift"))
        #expect(modernEnginesText.contains("StudioOnDeviceModelProvider.makePermissiveLocalSession("))
        #expect(modernEnginesText.contains("StudioOnDeviceModelProvider.makeContentTaggingSession("))
        #expect(!modernEnginesText.contains("LanguageModelSession().respond("))

        // Verify ALL Studio*AppleEngines.swift files route 100% through StudioOnDeviceModelProvider (zero direct LanguageModelSession init)
        let fm = FileManager.default
        let engineFiles = try fm.contentsOfDirectory(at: Self.viewModelsDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Studio") && $0.lastPathComponent.hasSuffix("AppleEngines.swift") }
        #expect(engineFiles.count >= 20)
        let vtEngineText = try Self.readText(Self.viewModelsDir.appending(path: "StudioVideoToolboxAppleEngines.swift"))
        #expect(vtEngineText.contains("VTFrameProcessor"))
        #expect(vtEngineText.contains("VTLowLatencySuperResolutionScalerConfiguration"))
        #expect(vtEngineText.contains("VTLowLatencyFrameInterpolationConfiguration"))
        #expect(vtEngineText.contains("VTTemporalNoiseFilterConfiguration"))
        #expect(vtEngineText.contains("VTMotionBlurConfiguration"))
        #expect(vtEngineText.contains("VNTranslationalImageRegistrationRequest"))
        #expect(vtEngineText.contains("VNGeneratePersonSegmentationRequest"))
        #expect(vtEngineText.contains("VNDetectFaceRectanglesRequest"))
        #expect(vtEngineText.contains(".hevcWithAlpha"))
        #expect(vtEngineText.contains("smartSubjectReframeVideo"))
        #expect(vtEngineText.contains("redactTextInVideo"))
        #expect(vtEngineText.contains("applyColorLUTToVideo"))
        #expect(vtEngineText.contains("CIColorCubeWithColorSpace"))
        #expect(vtEngineText.contains("convertSpatialVideo"))
        #expect(vtEngineText.contains("kVTDecompressionPropertyKey_RequestedMVHEVCVideoLayerIDs"))
        #expect(vtEngineText.contains("autoDuckBackgroundMusic"))
        #expect(vtEngineText.contains("sidechaincompress"))
        #expect(vtEngineText.contains("packageHLSStream"))
        #expect(vtEngineText.contains("embedVideoChapters"))
        #expect(vtEngineText.contains("generateColorScopes"))
        #expect(vtEngineText.contains("denoiseAudio"))
        #expect(vtEngineText.contains("pitchShiftAudio"))
        #expect(vtEngineText.contains("AVAudioUnitTimePitch"))
        #expect(vtEngineText.contains("measureLoudnessLUFS"))
        #expect(vtEngineText.contains("ebur128=peak=true"))
        #expect(vtEngineText.contains("createTimelapseVideo"))
        #expect(vtEngineText.contains("crossfadeMergeVideos"))
        #expect(vtEngineText.contains("createVideoGridWall"))
        #expect(vtEngineText.contains("deflickerVideo"))
        #expect(vtEngineText.contains("deinterlaceVideo"))
        #expect(vtEngineText.contains("reverseAudio"))
        #expect(vtEngineText.contains("applyAudioReverb"))
        #expect(vtEngineText.contains("AVAudioUnitReverb"))
        #expect(vtEngineText.contains("chromaKeyVideo"))
        #expect(vtEngineText.contains("burnTimecodeOnVideo"))
        #expect(vtEngineText.contains("createKenBurnsVideo"))
        #expect(vtEngineText.contains("createVideoPreviewLoop"))
        #expect(vtEngineText.contains("freezeFrameHighlight"))
        #expect(vtEngineText.contains("applyAudioEQ"))
        #expect(vtEngineText.contains("AVAudioUnitEQ"))
        #expect(vtEngineText.contains("splitAudioBySilence"))
        #expect(vtEngineText.contains("generateEditProxyVideo"))
        #expect(vtEngineText.contains("detectVideoBlackAndFreezeFrames"))
        #expect(vtEngineText.contains("applyVideoVignetteAndGrain"))
        #expect(vtEngineText.contains("burnLowerThirdTitle"))
        #expect(vtEngineText.contains("compressAndLimitAudio"))
        #expect(vtEngineText.contains("applyAudioStereoProcessor"))
        #expect(vtEngineText.contains("applyAudioDelayEcho"))
        #expect(vtEngineText.contains("AVAudioUnitDelay"))
        #expect(vtEngineText.contains("runOfflineAVAudioUnitPipeline"))
        #expect(vtEngineText.contains("toneMapHDRVideo"))
        #expect(vtEngineText.contains("speedRampVideo"))
        #expect(vtEngineText.contains("fixAVSyncOffset"))
        #expect(vtEngineText.contains("addVideoProgressBar"))
        #expect(vtEngineText.contains("addLetterboxBars"))
        #expect(vtEngineText.contains("analyzeVideoBitrateProfile"))
        #expect(vtEngineText.contains("applyAudioNoiseGate"))
        #expect(vtEngineText.contains("createSeamlessAudioLoop"))
        #expect(vtEngineText.contains("analyzeAudioPhaseAndClipping"))
        #expect(vtEngineText.contains("applyVideoSplitToning"))
        #expect(vtEngineText.contains("sharpenVideoClarity"))
        #expect(vtEngineText.contains("applyVideoTiltShift"))
        #expect(vtEngineText.contains("analyzeVideoColorHistogramQC"))
        #expect(vtEngineText.contains("applyAudioHarmonicExciter"))
        #expect(vtEngineText.contains("applyAudioBitcrusher"))
        #expect(vtEngineText.contains("applyAudioResonantFilter"))
        #expect(vtEngineText.contains("analyzeAudioSpectralBalanceQC"))
        #expect(vtEngineText.contains("applyVideoChromaticAberration"))
        #expect(vtEngineText.contains("applyVideoToneCurve"))
        #expect(vtEngineText.contains("applyVideoSelectiveColorPop"))
        #expect(vtEngineText.contains("analyzeVideoExposureAndFrameRateQC"))
        #expect(vtEngineText.contains("applyAudioMultiBandCompressor"))
        #expect(vtEngineText.contains("applyAudioMonoBassAnchor"))
        #expect(vtEngineText.contains("applyAudioRingModulator"))
        #expect(vtEngineText.contains("analyzeAudioClippingAndSilenceQC"))
        #expect(vtEngineText.contains("applyVideoAnamorphicFlare"))
        #expect(vtEngineText.contains("applyVideoThermalFalseColor"))
        #expect(vtEngineText.contains("applyVideoGlitchScanlines"))
        #expect(vtEngineText.contains("analyzeVideoSharpnessAndNoiseQC"))
        #expect(vtEngineText.contains("applyAudioAutoWahFilter"))
        #expect(vtEngineText.contains("applyAudioStereoHaasWidener"))
        #expect(vtEngineText.contains("applyAudioSubHarmonicSynth"))
        #expect(vtEngineText.contains("analyzeAudioStereoFieldQC"))
        #expect(vtEngineText.contains("applyVideoCrossProcess"))
        #expect(vtEngineText.contains("applyVideoDiffusionGlow"))
        #expect(vtEngineText.contains("applyVideoRadialDodgeBurn"))
        #expect(vtEngineText.contains("analyzeVideoTemporalFlickerQC"))
        #expect(vtEngineText.contains("applyAudioPhaserEffect"))
        #expect(vtEngineText.contains("applyAudioMidSideEQ"))
        #expect(vtEngineText.contains("applyAudioSoftClipper"))
        #expect(vtEngineText.contains("analyzeAudioPitchAndTuningQC"))
        let imageIOEngineText = try Self.readText(Self.viewModelsDir.appending(path: "StudioImageIOAppleEngines.swift"))
        #expect(imageIOEngineText.contains("CGImageSourceCopyAuxiliaryDataInfoAtIndex"))
        #expect(imageIOEngineText.contains("kCGImageAuxiliaryDataTypeHDRGainMap"))
        #expect(imageIOEngineText.contains("kCGImageDestinationPreserveGainMap"))
        #expect(imageIOEngineText.contains("CGImageDestinationCopyImageSource"))
        #expect(imageIOEngineText.contains("editPhotoMetadataLossless"))
        #expect(imageIOEngineText.contains("createAnimatedWebPOrAPNG"))
        #expect(imageIOEngineText.contains("mergeExposureHDR"))
        #expect(imageIOEngineText.contains("createMultiPageTIFF"))
        #expect(imageIOEngineText.contains("createFaviconICO"))
        #expect(imageIOEngineText.contains("stitchPanorama"))
        #expect(imageIOEngineText.contains("mergeFocusStack"))
        #expect(imageIOEngineText.contains("createSpriteSheetPNG"))
        #expect(imageIOEngineText.contains("matchPhotoColorStyle"))
        #expect(imageIOEngineText.contains("makeSeamlessTexture"))
        #expect(imageIOEngineText.contains("extractFacePortraits"))
        #expect(imageIOEngineText.contains("simulateColorBlindness"))
        #expect(imageIOEngineText.contains("generateImageDiffHeatmap"))
        #expect(imageIOEngineText.contains("dehazeAndLocalClarity"))
        #expect(imageIOEngineText.contains("autoWhiteBalancePhoto"))
        #expect(imageIOEngineText.contains("analyzeSaliencyHeatmap"))
        #expect(imageIOEngineText.contains("createAnimatedHEICS"))
        #expect(imageIOEngineText.contains("applyPhotoFilmHalation"))
        #expect(imageIOEngineText.contains("applyPhotoToneCurve"))
        #expect(imageIOEngineText.contains("applyPhotoFilmGrainAndVignette"))
        #expect(imageIOEngineText.contains("analyzePhotoCompositionQC"))
        #expect(imageIOEngineText.contains("applyPhotoCrossProcess"))
        #expect(imageIOEngineText.contains("applyPhotoChromaticAberration"))
        #expect(imageIOEngineText.contains("applyPhotoRadialDodgeBurn"))
        #expect(imageIOEngineText.contains("analyzePhotoColorHarmonyQC"))
        #expect(imageIOEngineText.contains("applyPhotoAnamorphicFlare"))
        #expect(imageIOEngineText.contains("applyPhotoInfraredFalseColor"))
        #expect(imageIOEngineText.contains("applyPhotoSoftFocusDiffusion"))
        #expect(imageIOEngineText.contains("analyzePhotoDynamicRangeQC"))
        #expect(imageIOEngineText.contains("applyPhotoBleachBypass"))
        #expect(imageIOEngineText.contains("applyPhotoSunburstFlare"))
        #expect(imageIOEngineText.contains("applyPhotoGlitchScanlines"))
        #expect(imageIOEngineText.contains("analyzePhotoClippingAndColorCastQC"))
        for engineURL in engineFiles {
            let engineText = try Self.readText(engineURL)
            #expect(
                !engineText.contains("LanguageModelSession("),
                "Found direct LanguageModelSession( call in \(engineURL.lastPathComponent); route through StudioOnDeviceModelProvider"
            )
        }

        // Verify Studio UI, ViewModel & Siri Intents route 100% through StudioAgentRunner / StudioOnDeviceModelProvider (zero SmartPresetAssistant coupling)
        let studioViewText = try Self.readText(Self.repoRoot.appending(path: "MyConverter/MyConverter/Views/Studio/StudioWorkspaceView.swift"))
        #expect(workspaceText.contains("StudioAgentRunner.isOnDeviceModelAvailable"))
        #expect(workspaceText.contains("lastFollowUpFingerprint"))
        #expect(!workspaceText.contains("SmartPresetAssistant.availability"))
        #expect(!studioViewText.contains("SmartPresetAssistant.availability"))
        #expect(!intentsText.contains("SmartPresetAssistant.availability"))
        #expect(studioViewText.contains("StudioAgentRunner.onDeviceModelAvailability"))
        #expect(agentText.contains("enum StudioOnDeviceModelAvailability"))
        #expect(agentText.contains("nonisolated static var onDeviceModelAvailability: StudioOnDeviceModelAvailability"))
        #expect(agentText.contains("nonisolated static var isOnDeviceModelAvailable: Bool"))
        #expect(agentText.contains("makeContentTaggingSession("))
        #expect(agentText.contains("nonisolated static func tokenCount(for instructions: Instructions)"))
        #expect(!agentText.contains("tools: [any Tool],\n        instructions: String"))
        #expect(agentText.contains("using ONLY the live tools listed in the instructions"))
        #expect(profileText.contains("(effectiveKinds != attachedKinds || effectiveFileCount != fileCount)"))
        #expect(profileText.contains("awaitingMountedToolExecution.wrappedValue = !activeDomainQueue.wrappedValue.isEmpty || effectiveFileCount > 0"))
        #expect(profileText.contains("private func tier1InstructionsText(mountedTools: [any Tool]) -> String"))
        #expect(profileText.contains("let canActivateToolkit = mountedTools.contains { $0.name == \"activateMediaToolkit\" }"))
        #expect(profileText.contains("let mountedTier1Tools = tier1ToolsLive"))
        #expect(profileText.contains("!expandedTools.isEmpty"))
        #expect(profileText.contains("!mountedTier1Tools.isEmpty"))
        #expect(registryText.contains("ops.count >= 64"))
        #expect(registryText.contains("registeredLiveToolNames: Set<String>"))
        #expect(registryText.contains("aac_at/alac_at/libmp3lame"))
        #expect(agentText.contains("guard StudioOnDeviceModelProvider.isAvailable else { return }"))
        #expect(agentText.contains("guard StudioOnDeviceModelProvider.isAvailable else { return [] }"))
        #expect(workspaceText.contains("guard lastInitialSuggestionsFingerprint == StudioCapabilityRegistry.capabilityFingerprint else"))
        #expect(workspaceText.contains("guard liveTypingQueryKey.hasPrefix(\"\\(StudioCapabilityRegistry.capabilityFingerprint)|\") else"))
        #expect(workspaceText.contains("lastFollowUpFingerprint == StudioCapabilityRegistry.capabilityFingerprint"))

        // Zero stale deleted legacy tool names in Siri intents and SKILL.md
        let deletedLegacyTools = [
            "deliverTextResult",
            "readAttachedTextFile",
            "createCalendarInvite",
            "createContactCard",
            "createSlideDeck",
            "createChecklistPDF",
            "createFlashcardsPDF",
            "createSocialCarousel",
            "createTimelineInfographic",
            "createComparisonMatrix",
            "createQuoteCard",
            "createMindMap",
            "createDataChart",
            "compareTextFiles",
            "generateVoiceoverAudio"
        ]
        for legacy in deletedLegacyTools {
            #expect(!intentsText.contains(legacy), "Stale legacy tool name '\(legacy)' found in SiriStudioAgentIntents.swift")
            #expect(!skillText.contains(legacy), "Stale legacy tool name '\(legacy)' found in SKILL.md")
        }
    }

    @Test
    func fifoAsyncTurnstilePreventsActorReentrancyRaces() async {
        actor SerializedChainHarness {
            private var isBusy = false
            private var waiters: [CheckedContinuation<Void, Never>] = []
            private(set) var currentValue = "original"
            private(set) var events: [String] = []

            private func begin() async {
                if isBusy {
                    await withCheckedContinuation { waiters.append($0) }
                }
                isBusy = true
            }

            private func end() {
                if !waiters.isEmpty {
                    waiters.removeFirst().resume()
                } else {
                    isBusy = false
                }
            }

            func runStep(name: String, delayMs: UInt64, transform: @Sendable (String) -> String) async {
                await begin()
                defer { end() }
                let input = currentValue
                events.append("start:\(name):\(input)")
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
                currentValue = transform(input)
                events.append("end:\(name):\(currentValue)")
            }
        }

        let harness = SerializedChainHarness()
        let first = Task {
            await harness.runStep(name: "step1", delayMs: 40) { "\($0)->cutout" }
        }
        try? await Task.sleep(nanoseconds: 5_000_000)
        let second = Task {
            await harness.runStep(name: "step2", delayMs: 5) { "\($0)->zip" }
        }
        await first.value
        await second.value

        let events = await harness.events
        let finalValue = await harness.currentValue
        #expect(finalValue == "original->cutout->zip")
        #expect(events == [
            "start:step1:original",
            "end:step1:original->cutout",
            "start:step2:original->cutout",
            "end:step2:original->cutout->zip"
        ])
    }

    @Test
    func zipStagingLeafFilenameSanitizationStripsDirectoryComponents() {
        let chainedPaths = ["nested/dir/photo_cutout.png", "/tmp/out/clip.mkv", "plain.jpg"]
        let sanitized = chainedPaths.map { URL(filePath: $0).lastPathComponent }
        #expect(sanitized == ["photo_cutout.png", "clip.mkv", "plain.jpg"])
    }

    @Test
    func expandedAtomicMediaCapabilitiesAndExifOrientationFixAreSynchronized() throws {
        let actionsSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioResolvedAction.swift"))
        let toolsSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        let executorSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioActionExecutor.swift"))
        let imageEngineSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioImageIOAppleEngines.swift"))
        let skillDoc = try Self.readText(Self.skillMarkdownURL)

        let expectedActions = [
            "colorCorrectVideo", "correctVideoLensDistortion", "splitVideoByScenes",
            "addSafeZoneGuide", "addVideoAudioSpectrumOverlay", "applyAudioDeEsser",
            "removeAudioMainsHum", "applyVocalEffect", "analyzeAudioBPMAndKey",
            "recoverPhotoShadowsHighlights", "replacePhotoColorHue", "analyzeImageHistogramQC",
            "autoWhiteBalanceVideo", "recoverVideoShadowsHighlights", "dehazeVideo",
            "cropVideoMargins", "applyAudioModulation", "repairAudioDCOffsetAndClicks",
            "enhanceAudioSubBass", "analyzeAudioDynamicRangeQC", "correctPhotoLensAberration",
            "sharpenPhotoClarity", "applyPhotoSplitToning", "analyzePhotoSharpnessAndGamutQC",
            "convertVideoLogToRec709", "applyVideoHalationGlow", "normalizeVideoFrameRate",
            "analyzeVideoMotionAndExposureQC", "applyAudioTransientShaper", "applyAudioTapeSaturation",
            "applyAudioShapedFade", "analyzeAudioSpeechClarityQC", "applyPhotoOrtonGlow",
            "correctPhotoPerspective", "applyPhotoChannelMixer", "analyzePhotoNoiseAndExposureQC",
            "applyVideoSplitToning", "sharpenVideoClarity", "applyVideoTiltShift",
            "analyzeVideoColorHistogramQC", "applyAudioHarmonicExciter", "applyAudioBitcrusher",
            "applyAudioResonantFilter", "analyzeAudioSpectralBalanceQC", "applyPhotoFilmHalation",
            "applyPhotoToneCurve", "applyPhotoFilmGrainAndVignette", "analyzePhotoCompositionQC",
            "applyVideoChromaticAberration", "applyVideoToneCurve", "applyVideoSelectiveColorPop",
            "analyzeVideoExposureQC", "applyAudioMultiBandCompressor", "applyAudioMonoBassAnchor",
            "applyAudioRingModulator", "analyzeAudioClippingQC", "applyPhotoCrossProcess",
            "applyPhotoChromaticAberration", "applyPhotoRadialDodgeBurn", "analyzePhotoColorHarmonyQC",
            "applyVideoAnamorphicFlare", "applyVideoThermalFalseColor", "applyVideoGlitchScanlines",
            "analyzeVideoSharpnessAndNoiseQC", "applyAudioAutoWahFilter", "applyAudioStereoHaasWidener",
            "applyAudioSubHarmonicSynth", "analyzeAudioStereoFieldQC", "applyPhotoAnamorphicFlare",
            "applyPhotoInfraredFalseColor", "applyPhotoSoftFocusDiffusion", "analyzePhotoDynamicRangeQC",
            "applyVideoCrossProcess", "applyVideoDiffusionGlow", "applyVideoRadialDodgeBurn",
            "analyzeVideoTemporalFlickerQC", "applyAudioPhaserEffect", "applyAudioMidSideEQ",
            "applyAudioSoftClipper", "analyzeAudioPitchAndTuningQC", "applyPhotoBleachBypass",
            "applyPhotoSunburstFlare", "applyPhotoGlitchScanlines", "analyzePhotoClippingAndColorCastQC"
        ]
        for action in expectedActions {
            #expect(actionsSrc.contains("case \(action)"), "Missing action case \(action)")
            #expect(executorSrc.contains(".\(action)"), "Missing executor handler for \(action)")
        }

        let expectedOps = [
            "colorCorrect", "correctLensDistortion", "splitByScenes",
            "addSafeZoneGuide", "addAudioSpectrumOverlay", "deEssAudio",
            "removeMainsHum", "applyVocalEffect", "analyzeAudioBPMAndKey",
            "recoverShadowsHighlights", "replaceColorHue", "analyzeImageHistogramQC",
            "autoWhiteBalance", "dehaze", "cropMargins",
            "audioModulation", "repairClicksAndDC", "enhanceSubBass",
            "analyzeAudioDynamicRangeQC", "correctLensAberration", "sharpenClarity",
            "splitToning", "analyzePhotoSharpnessGamutQC",
            "logToRec709", "halationGlow", "normalizeFrameRate", "analyzeVideoMotionQC",
            "transientShaper", "tapeSaturation", "shapeFadeCurve", "analyzeAudioSpeechQC",
            "ortonGlow", "correctPerspective", "channelMixer", "analyzePhotoNoiseQC",
            "tiltShift", "analyzeVideoColorQC", "harmonicExciter", "bitcrusher",
            "resonantFilter", "analyzeAudioSpectralQC", "toneCurve", "filmGrainVignette",
            "analyzePhotoCompositionQC",
            "chromaticAberration", "selectiveColorPop", "analyzeVideoExposureQC",
            "multiBandCompress", "monoBassAnchor", "ringModulator", "analyzeAudioClippingQC",
            "crossProcess", "radialDodgeBurn", "analyzePhotoColorHarmonyQC",
            "anamorphicFlare", "falseColorThermal", "crtScanlines", "analyzeVideoSharpnessQC",
            "autoWah", "haasWidener", "subHarmonicSynth", "analyzeAudioStereoQC",
            "infraredAerochrome", "blackProMist", "analyzePhotoDynamicRangeQC",
            "analyzeVideoFlickerQC", "phaser", "midSideEQ", "softClipper", "analyzeAudioPitchQC",
            "bleachBypass", "sunburstFlare", "analyzePhotoColorCastQC"
        ]
        for op in expectedOps {
            #expect(toolsSrc.contains("\"\(op)\""), "Missing tool operation \(op)")
            #expect(skillDoc.contains(op), "Missing SKILL.md entry for \(op)")
        }

        #expect(skillDoc.contains("464 `StudioResolvedAction`"))
        #expect(toolsSrc.contains("cropMargins requires at least one positive margin percentage"))
        #expect(toolsSrc.contains("highlightKeywords requires at least one keyword in textOrPassword"))
        #expect(toolsSrc.contains("addHeaderFooter requires header and/or footer text in textOrPassword"))
        #expect(toolsSrc.contains("transcodeMedia requires a non-empty outputExtension"))
        #expect(toolsSrc.contains("trim received an invalid range where endSeconds"))
        #expect(toolsSrc.contains("trimAudio received an invalid range where endSeconds"))
        #expect(toolsSrc.contains("pitchShiftAudio requires a non-zero semitone shift"))
        #expect(toolsSrc.contains("modifyPages requires either splitOrReverse=true"))
        #expect(imageEngineSrc.contains("private static func loadOrientedCGImage("))
        #expect(imageEngineSrc.contains("applyOrientationProperty: true"))
    }

    @Test
    func dynamicProfileHasDomainAgnosticLoopBreakerAndStageAutoRetirement() throws {
        let registrySrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let profileSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioDynamicProfile.swift"))
        let agentSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgent.swift"))
        let toolsSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))

        #expect(registrySrc.contains("executedActionSignatures"))
        #expect(!registrySrc.contains("lastExecutedActionKind"))
        #expect(registrySrc.contains("consumeDuplicateBlockFlag"))
        #expect(registrySrc.contains("Unknown manageWorkspaceFiles operation"))
        #expect(profileSrc.contains("studioConsecutiveDuplicateBlocks"))
        #expect(profileSrc.contains("consecutiveDuplicateBlocks.wrappedValue >= 3"))
        #expect(!profileSrc.contains("tools.removeAll { $0.name == \"askUserClarification\" }"))
        #expect(profileSrc.contains(".maximumResponseTokens(clarificationAsked.wrappedValue ? 128 : nil)"))
        #expect(!profileSrc.contains("studioConsecutiveSameDomainCalls"))
        #expect(!profileSrc.contains("sameDomainCheckpoint"))
        #expect(registrySrc.contains("outputFiles: finalFiles"))
        #expect(agentSrc.contains("reasoningLevel: .moderate"))
        #expect(profileSrc.contains("activeDomainQueue.wrappedValue.removeAll { $0 == executedDomain }"))
        #expect(profileSrc.contains("if totalTokens > maxTier2ToolSchemaTokens || (activeDomainTools.count + 2) > effectiveSlotCap"))
        #expect(registrySrc.contains("let maxToolCalls: Int"))
        #expect(agentSrc.contains("let requireInitialToolCall = false"))
        #expect(agentSrc.contains("maxToolCalls: budget.maxToolCalls"))
        #expect(agentSrc.contains("Active workspace files are already loaded from the previous turn's outputs"))
        #expect(!agentSrc.contains("selectCodexReasoningLevel"))
        #expect(agentSrc.contains("stripLeadingInternalToolPrefix("))
        #expect(agentSrc.contains("NEVER include raw filenames or internal tool/operation identifiers"))
        #expect(agentSrc.contains("skip inspection tools when the metadata above already has what you need"))
        #expect(profileSrc.contains("let needsLatestOutputSelection ="))
        #expect(toolsSrc.contains("Unknown operation '\\(arguments.operation)' for \\(name)."))

        // Prevent macOS 27 ImageIO 20-byte JPEG/PNG corruption from kCFNull in CGImageDestinationAddImage
        let stripIntentSrc = try Self.readText(Self.intentsDir.appending(path: "SiriSpeechPDFAndCompositionIntents.swift"))
        let polarisSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioPolarisAppleEngines.swift"))
        #expect(!stripIntentSrc.contains("kCFNull"))
        #expect(!polarisSrc.contains("kCFNull"))
    }

    @Test
    func pure22DomainArchitectureAnd4K8KMenuCompressionWorkCorrectly() throws {
        let registrySrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let profileSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioDynamicProfile.swift"))
        let agentSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgent.swift"))

        // 1. Pure 22-domain registry with dynamic token-budget menu adaptation and zero 1st-stage filtering
        #expect(registrySrc.contains("nonisolated struct StudioOnDeviceBudget"))
        #expect(registrySrc.contains("contextTokensOverride: Int? = nil"))
        #expect(registrySrc.contains("estimatedFullTokens <= budget.tier1MenuTokenBudget"))
        #expect(registrySrc.contains("estimatedCompactTokens <= budget.tier1MenuTokenBudget"))
        #expect(!registrySrc.contains("let compactFor4K = resolvedContextTokens < 8_192"))
        #expect(registrySrc.contains("nonisolated static func compactToolDescriptionForConstrainedContext("))
        #expect(!registrySrc.contains("isTranscodeAdjacentDomain"))
        #expect(!registrySrc.contains("id: \"core-transcode\""))
        #expect(!registrySrc.contains("id: \"core-inspect\""))

        // Verify relevantDomains & domainCatalogForAgent do not apply minFileCount or supportedKinds filtering
        let relStart = try #require(registrySrc.range(of: "nonisolated static func relevantDomains("))
        let compactStart = try #require(registrySrc.range(of: "nonisolated static func compactToolDescriptionForConstrainedContext("))
        let relBody = String(registrySrc[relStart.lowerBound..<compactStart.lowerBound])
        #expect(!relBody.contains("desc.minFileCount"))
        #expect(!relBody.contains("desc.supportedKinds"))

        let catStart = try #require(registrySrc.range(of: "nonisolated static func domainCatalogForAgent("))
        let fpStart = try #require(registrySrc.range(of: "nonisolated static let capabilityFingerprint: String"))
        let catBody = String(registrySrc[catStart.lowerBound..<fpStart.lowerBound])
        #expect(!catBody.contains("desc.minFileCount"))
        #expect(!catBody.contains("desc.supportedKinds"))

        // 2. Pure Tier-1 meta tools & zero domain favoritism in StudioAgent prompts
        let buildCoreStart = try #require(agentSrc.range(of: "private nonisolated static func buildCoreTools("))
        let buildDomainStart = try #require(agentSrc.range(of: "nonisolated static func buildDomainTools("))
        let buildCoreBody = String(agentSrc[buildCoreStart.lowerBound..<buildDomainStart.lowerBound])
        #expect(!buildCoreBody.contains("StudioTranscodeMediaTool"))
        #expect(!buildCoreBody.contains("StudioMediaInspectTool"))

        let promptStart = try #require(agentSrc.range(of: "let coreSystemPrompt: String"))
        let promptEnd = try #require(agentSrc.range(of: "let tier1Instructions ="))
        let corePromptBody = String(agentSrc[promptStart.lowerBound..<promptEnd.lowerBound])
        #expect(!corePromptBody.contains("mediaTranscode"))
        #expect(!corePromptBody.contains("mediaInspect"))
        #expect(!corePromptBody.contains("transcodeMedia"))
        #expect(!corePromptBody.contains("inspectOrCompareMedia"))

        let compactPromptStart = try #require(agentSrc.range(of: "let compactSystemPrompt: String"))
        let compactPromptEnd = try #require(agentSrc.range(of: "let relevantRecoveryDomains ="))
        let compactPromptBody = String(agentSrc[compactPromptStart.lowerBound..<compactPromptEnd.lowerBound])
        #expect(!compactPromptBody.contains("mediaTranscode"))
        #expect(!compactPromptBody.contains("mediaInspect"))

        #expect(!profileSrc.contains("StudioTranscodeMediaTool"))
        #expect(!profileSrc.contains("StudioMediaInspectTool"))
        #expect(!profileSrc.contains("studioLiveHasTranscodableMedia"))
    }

    @Test
    func fullAutonomousWorkspaceFileSelectionHasZeroHardcodedChaining() throws {
        let registrySrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let profileSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioDynamicProfile.swift"))
        let toolsSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        let agentSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgent.swift"))

        // 1. Unified workspace pool + DAG leaf output tracking, zero hardcoded switch-action chaining
        #expect(registrySrc.contains("private(set) var producedOutputPool: [StudioOutputFile] = []"))
        #expect(registrySrc.contains("private var consumedOutputURLs: Set<URL> = []"))
        #expect(registrySrc.contains("private func unifiedWorkspacePool()"))
        #expect(registrySrc.contains("private func workspacePoolSummary() -> String"))
        #expect(registrySrc.contains("private func recordProducedOutputs(_ outputs: [StudioOutputFile])"))
        #expect(registrySrc.contains("case \"useLatestOutputs\":"))
        #expect(registrySrc.contains("case \"useAllProducedOutputs\":"))

        let execStart = try #require(registrySrc.range(of: "func executeAction("))
        let synthStart = try #require(registrySrc.range(of: "func synthesizeLongExtractedText("))
        let execBody = String(registrySrc[execStart.lowerBound..<synthStart.lowerBound])
        #expect(!execBody.contains("switch action {"))
        #expect(!execBody.contains("func isNotSuperseded("))
        #expect(!execBody.contains("currentFiles = nextFiles"))

        // 2. DynamicProfile guarantees manageWorkspaceFiles mounting whenever produced outputs exist and tracks unselected outputs
        #expect(profileSrc.contains("studioLiveProducedOutputCount"))
        #expect(profileSrc.contains("studioHasUnselectedLatestOutput"))
        #expect(profileSrc.contains("private var hasSelectableWorkspacePool: Bool"))
        #expect(profileSrc.contains("addRequired(selector)"))
        #expect(profileSrc.contains("private var maxWorkspaceSwitches: Int { max(12, maxToolCalls + 4) }"))
        #expect(!profileSrc.contains("private let maxWorkspaceSwitches = 4"))

        // 3. Tool schema & prompts instruct autonomous file selection via manageWorkspaceFiles
        #expect(toolsSrc.contains("\"useLatestOutputs\""))
        #expect(!toolsSrc.contains("each step automatically passes its output files forward"))
        #expect(!agentSrc.contains("Each step automatically passes its output files forward"))
        #expect(agentSrc.contains("trimmed.hasPrefix(\"Workspace pool\")"))
        #expect(agentSrc.contains("trimmed.hasPrefix(\"Active files\")"))
        #expect(registrySrc.contains("Active files are STILL:"))
    }

    @Test("Tool handlers reject missing required arguments instead of silent dummy defaults, activateMediaToolkit omits duplicate domain list, and Siri intent counts are current")
    func noSilentDummyFallbacksOrDuplicateDomainListInToolSchemas() throws {
        let toolsSrc = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        let intentSrc = try Self.readText(
            Self.repoRoot.appending(path: "MyConverter/MyConverter/Intents/SiriStudioAgentIntents.swift")
        )

        // 1. StudioActivateToolkitTool.description must not duplicate the 22-domain list already in its parameter schema
        let descStart = try #require(toolsSrc.range(of: "struct StudioActivateToolkitTool"))
        let argsStart = try #require(toolsSrc.range(of: "struct Arguments: ConvertibleFromGeneratedContent", range: descStart.upperBound..<toolsSrc.endIndex))
        let toolkitHeader = String(toolsSrc[descStart.lowerBound..<argsStart.lowerBound])
        #expect(!toolkitHeader.contains("domainsText"))
        #expect(!toolkitHeader.contains("allowedDomainNames.joined"))

        // 2. No silent dummy-data fallbacks on missing/invalid required arguments
        let forbiddenFallbacks = [
            "arguments.qrContent ?? \"https://apple.com\"",
            "arguments.qrContent ?? \"1234567890\"",
            "arguments.qrContent ?? \"MyWiFi\"",
            "?? .discordCompact",
            ".encryptPDF(password: arguments.textOrPassword ?? \"\")",
            ".decryptPDF(password: arguments.textOrPassword ?? \"\")",
            "labels.isEmpty ? [\"A\", \"B\", \"C\"]",
            "labels.isEmpty ? [\"1\", \"2\", \"3\"]",
            "labels.isEmpty ? [\"Idea 1\", \"Idea 2\"]",
            "primary.isEmpty ? [\"Overview\"]",
            "primary.isEmpty ? [\"Service\"]",
            "primary.isEmpty ? [\"Item 1\"]",
            "primary.isEmpty ? [\"Question 1\"]",
            "primary.isEmpty ? [\"Experience\"]",
            "primary.isEmpty ? [\"Phase 1\"]",
            "primary.isEmpty ? [\"Option A\", \"Option B\"]",
            "arguments.overlayText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? \"Speaker\"",
            "arguments.coverTitle ?? \"Cover\"",
            "arguments.captionOrText ?? \"MyConverter Studio\"",
            "arguments.captionOrText ?? \"PROOF\"",
            "arguments.overlayText ?? \"MyConverter Studio\"",
            "arguments.textOrPassword ?? \"CONFIDENTIAL\"",
            "arguments.titleOrHint ?? \"Studio Poster\"",
            "arguments.titleOrHint ?? \"Studio Title\""
        ]
        for forbidden in forbiddenFallbacks {
            #expect(!toolsSrc.contains(forbidden), "Found forbidden silent dummy fallback: \(forbidden)")
        }
        #expect(toolsSrc.contains("trim requires at least startSeconds or endSeconds"))
        #expect(toolsSrc.contains("trimAudio requires at least startSeconds or endSeconds"))
        #expect(toolsSrc.contains("burnLowerThird requires a non-empty speaker name"))
        #expect(toolsSrc.contains("createTitleThumbnail requires a non-empty coverTitle"))
        #expect(toolsSrc.contains("watermark requires non-empty watermark text in captionOrText"))
        #expect(toolsSrc.contains("tiledWatermark requires non-empty watermark text in captionOrText"))
        #expect(toolsSrc.contains("fixAVSyncOffset requires a non-zero offset in startSeconds"))
        #expect(toolsSrc.contains("addTextOverlay requires non-empty text in overlayText"))
        #expect(toolsSrc.contains("prependCoverPage requires a non-empty cover title in textOrPassword"))
        #expect(toolsSrc.contains("watermark requires non-empty watermark text in textOrPassword"))
        #expect(toolsSrc.contains("gradientPoster requires a non-empty title in titleOrHint"))
        #expect(toolsSrc.contains("introTitleVideo requires a non-empty title in titleOrHint"))
        #expect(toolsSrc.contains("quoteCardPNG requires non-empty quote text in titleOrName"))
        #expect(toolsSrc.contains("certificatePDF requires a non-empty recipient name in title"))
        #expect(toolsSrc.contains("checkCompatibility requires a non-empty targetFormat"))
        #expect(toolsSrc.contains("replaceColorHue requires a target color in styleOrMode"))
        #expect(toolsSrc.contains("freezeFrame requires a timestamp in startSeconds"))
        #expect(toolsSrc.contains("speedRamp requires startSeconds and/or endSeconds"))
        #expect(toolsSrc.contains("captureFrameAtTimestamp requires a non-negative timestampSeconds"))
        #expect(toolsSrc.contains("editSubtitles in 'shift' mode requires a non-zero shiftSeconds"))
        #expect(toolsSrc.contains("translate requires a non-empty target language code"))
        #expect(toolsSrc.contains("calendarICS requires a non-empty event title"))
        #expect(toolsSrc.contains("contactVCard requires a non-empty contact name"))
        #expect(toolsSrc.contains("businessCardPNG requires a non-empty person name"))
        #expect(toolsSrc.contains("socialCarouselPNGs requires non-empty slide headlines"))
        #expect(toolsSrc.contains("selectiveColorPop requires aspectOrBackdrop specifying the target hue name"))
        #expect(toolsSrc.contains("convertStructuredConfig requires targetFormatOrMode set to json, yaml, or toml"))
        #expect(toolsSrc.contains("vaultEncryptDecrypt requires targetFormatOrMode set to encrypt, decrypt, unlock, or auto"))
        #expect(!toolsSrc.contains("case \"vaultEncryptDecrypt\":\n            action = .encryptOrDecryptVault(mode: fmt,"))

        // 3. Siri intent reflects 22 domains and 29 tools
        #expect(intentSrc.contains("29 native & FFmpeg tools across 22 domains"))
        #expect(intentSrc.contains("(22 domains, 29 tools:"))
        #expect(!intentSrc.contains("19 domains"))
        #expect(!intentSrc.contains("28 tools"))
    }
}
