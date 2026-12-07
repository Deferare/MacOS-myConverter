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
        let directories = [Self.viewModelsDir, Self.intentsDir]
        for dir in directories {
            let urls = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "swift" }
            for url in urls {
                let text = try Self.readText(url)
                #expect(
                    !text.contains("PrivateCloudComputeModel"),
                    "Found forbidden PrivateCloudComputeModel reference in \(url.lastPathComponent)"
                )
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

        #expect(domains.count == 19)
        for requiredNewDomain in [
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
        let workspaceText = try Self.readText(Self.viewModelsDir.appending(path: "StudioWorkspaceModel.swift"))
        let toolsText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        let agentText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgent.swift"))
        let registryText = try Self.readText(Self.viewModelsDir.appending(path: "StudioCapabilityRegistry.swift"))
        let combinedAgentTools = toolsText + "\n" + agentText + "\n" + registryText

        let enumStart = try #require(workspaceText.range(of: "nonisolated enum StudioResolvedAction: Sendable"))
        let afterEnum = workspaceText[enumStart.lowerBound...]
        let enumEnd = try #require(afterEnum.range(of: "nonisolated var requiresInputFiles: Bool"))
        let enumBody = String(afterEnum[..<enumEnd.lowerBound])

        let regex = try Regex(#"(?m)^\s*case\s+([A-Za-z0-9_]+)"#)
        let actions = enumBody.matches(of: regex).map { String($0.output[1].substring ?? "") }

        #expect(actions.count == 311)

        for removedLegacy in [
            "convertStructuredData",
            "shiftSubtitleTiming",
            "stripSubtitleTimestamps",
            "compareTextDocuments"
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
    func studioAgentToolsDefinesAll28FoundationModelsTools() throws {
        let toolsText = try Self.readText(Self.viewModelsDir.appending(path: "StudioAgentTools.swift"))
        let regex = try Regex(#"(?m)^nonisolated struct (Studio[A-Za-z0-9_]+Tool): Tool"#)
        let toolStructs = toolsText.matches(of: regex).map { String($0.output[1].substring ?? "") }
        #expect(toolStructs.count == 28)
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
        for domain in [
            "mediaAILab",
            "designAndMotionLab",
            "devAndDataLab",
            "knowledgeAndResearchLab",
            "templatesAndUtilities"
        ] {
            #expect(skillText.contains(domain), "SKILL.md missing Tier-2 domain \(domain)")
        }
    }
}
