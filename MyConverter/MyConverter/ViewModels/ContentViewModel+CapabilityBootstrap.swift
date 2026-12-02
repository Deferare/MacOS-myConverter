import Foundation

extension ContentViewModel {
    func markCapabilityBootstrapNeedsRefresh(for kinds: [MediaKind]) {
        capabilityWarmState.markNeedsWarm(for: uniqueMediaKinds(kinds))
    }

    func scheduleCapabilityBootstrap(for kinds: [MediaKind]) {
        let requestedKinds = uniqueMediaKinds(kinds)
        guard !requestedKinds.isEmpty else { return }
        let resolvedFFmpegRuntimeIdentity = services.ffmpegRuntimeProvider.makeRuntime()?.cacheIdentity
        capabilityWarmState.invalidateIfNeeded(for: resolvedFFmpegRuntimeIdentity)
        let pendingKinds = capabilityWarmState.pendingKinds(in: requestedKinds)
        guard !pendingKinds.isEmpty else {
            PerformanceSignpost.event(
                "CapabilityBootstrapSkip",
                message: pendingKindsDescription(for: requestedKinds)
            )
            return
        }

        cancelTask(&taskState.capabilityBootstrapTask)
        PerformanceSignpost.event(
            "CapabilityBootstrapSchedule",
            message: pendingKindsDescription(for: pendingKinds)
        )

        let runtimeProvider = services.ffmpegRuntimeProvider
        taskState.capabilityBootstrapTask = Task { [weak self] in
            guard let self else { return }
            let warmed = await warmDefaultCapabilities(
                for: pendingKinds,
                runtimeProvider: runtimeProvider
            )

            guard !Task.isCancelled else { return }
            applyWarmedDefaultCapabilitiesIfNeeded(warmed)
            capabilityWarmState.markWarmed(
                pendingKinds,
                ffmpegRuntimeIdentity: resolvedFFmpegRuntimeIdentity
            )
            PerformanceSignpost.event(
                "CapabilityBootstrapApply",
                message: pendingKindsDescription(for: pendingKinds)
            )
            taskState.capabilityBootstrapTask = nil
        }
    }
}

extension ContentViewModel.MediaKind {
    func markCapabilityBootstrapNeedsRefresh(in viewModel: ContentViewModel) {
        viewModel.markCapabilityBootstrapNeedsRefresh(for: [self])
    }

    func scheduleCapabilityBootstrap(in viewModel: ContentViewModel) {
        viewModel.scheduleCapabilityBootstrap(for: [self])
    }
}

// MARK: - CapabilityBootstrapBehavior

extension ContentViewModel.MediaKind {
    private struct CapabilityBootstrapBehavior: Sendable {
        let applyPlaceholderCapabilities: @MainActor @Sendable (ContentViewModel) -> Void
        let warmedDefaultCapability: @Sendable (any FFmpegRuntimeProviding) -> ContentViewModel.WarmedDefaultCapability
    }

    nonisolated private static let capabilityBootstrapBehaviorByKind: [Self: CapabilityBootstrapBehavior] = [
        .video: CapabilityBootstrapBehavior(
            applyPlaceholderCapabilities: { viewModel in
                viewModel.applyAvailableOutputFormats(
                    ContentViewModelSupport.placeholderVideoFormats(),
                    using: ContentViewModel.videoOutputFormatDescriptor,
                    postApply: {
                        Self.video.applyPlaceholderCodecOptions(to: viewModel)
                    }
                )
            },
            warmedDefaultCapability: { runtimeProvider in
                let warmedFormats = VideoConversionEngine.defaultOutputFormats(
                    runtimeProvider: runtimeProvider
                )
                return ContentViewModel.WarmedDefaultCapability { viewModel in
                    Self.video.applyWarmedOutputFormatsIfIdle(
                        warmedFormats,
                        in: viewModel,
                        formatDescriptor: ContentViewModel.videoOutputFormatDescriptor,
                        postApply: {
                            Self.video.refreshCodecOptions(in: viewModel)
                        }
                    )
                }
            }
        ),
        .image: CapabilityBootstrapBehavior(
            applyPlaceholderCapabilities: { viewModel in
                viewModel.applyAvailableOutputFormats(
                    ContentViewModelSupport.placeholderImageFormats(),
                    using: ContentViewModel.imageOutputFormatDescriptor
                )
            },
            warmedDefaultCapability: { runtimeProvider in
                let warmedFormats = ImageConversionEngine.defaultOutputFormats(
                    using: runtimeProvider.makeRuntime()
                )
                return ContentViewModel.WarmedDefaultCapability { viewModel in
                    Self.image.applyWarmedOutputFormatsIfIdle(
                        warmedFormats,
                        in: viewModel,
                        formatDescriptor: ContentViewModel.imageOutputFormatDescriptor
                    )
                }
            }
        ),
        .audio: CapabilityBootstrapBehavior(
            applyPlaceholderCapabilities: { viewModel in
                viewModel.applyAvailableOutputFormats(
                    ContentViewModelSupport.placeholderAudioFormats(),
                    using: ContentViewModel.audioOutputFormatDescriptor,
                    postApply: {
                        Self.audio.applyPlaceholderCodecOptions(to: viewModel)
                    }
                )
            },
            warmedDefaultCapability: { runtimeProvider in
                let warmedFormats = VideoConversionEngine.defaultAudioOutputFormats(
                    runtimeProvider: runtimeProvider
                )
                return ContentViewModel.WarmedDefaultCapability { viewModel in
                    Self.audio.applyWarmedOutputFormatsIfIdle(
                        warmedFormats,
                        in: viewModel,
                        formatDescriptor: ContentViewModel.audioOutputFormatDescriptor,
                        postApply: {
                            Self.audio.refreshCodecOptions(in: viewModel)
                        }
                    )
                }
            }
        )
    ]

    nonisolated private var capabilityBootstrapBehavior: CapabilityBootstrapBehavior {
        Self.capabilityBootstrapBehaviorByKind[self] ?? Self.capabilityBootstrapBehaviorByKind[.video]!
    }

    func applyPlaceholderCapabilities(to viewModel: ContentViewModel) {
        capabilityBootstrapBehavior.applyPlaceholderCapabilities(viewModel)
    }

    func applyWarmedOutputFormatsIfIdle<Format>(
        _ warmedFormats: [Format],
        in viewModel: ContentViewModel,
        formatDescriptor: ContentViewModel.OutputFormatDescriptor<Format>,
        postApply: () -> Void = {}
    ) {
        guard !hasSelectedSource(in: viewModel),
              !isAnalyzing(in: viewModel) else {
            return
        }

        viewModel.applyAvailableOutputFormats(
            warmedFormats,
            using: formatDescriptor,
            postApply: postApply
        )
    }

    nonisolated func warmedDefaultCapability(
        runtimeProvider: any FFmpegRuntimeProviding
    ) -> ContentViewModel.WarmedDefaultCapability {
        capabilityBootstrapBehavior.warmedDefaultCapability(runtimeProvider)
    }
}

// MARK: - CapabilityWarmSupport

extension ContentViewModel {
    struct WarmedDefaultCapability: Sendable {
        let applyIfIdle: @MainActor @Sendable (ContentViewModel) -> Void
    }

    func uniqueMediaKinds(_ kinds: [MediaKind]) -> [MediaKind] {
        var seen: Set<MediaKind> = []
        return kinds.filter { seen.insert($0).inserted }
    }

    func applyWarmedDefaultCapabilitiesIfNeeded(_ warmedCapabilities: [WarmedDefaultCapability]) {
        for capability in warmedCapabilities {
            capability.applyIfIdle(self)
        }
    }

    func warmDefaultCapabilities(
        for kinds: [MediaKind],
        runtimeProvider: any FFmpegRuntimeProviding
    ) async -> [WarmedDefaultCapability] {
        await detachedTaskValue(priority: .userInitiated) {
            await withTaskGroup(
                of: WarmedDefaultCapability.self,
                returning: [WarmedDefaultCapability].self
            ) { group in
                for kind in kinds {
                    group.addTask {
                        kind.warmedDefaultCapability(runtimeProvider: runtimeProvider)
                    }
                }

                var warmed: [WarmedDefaultCapability] = []
                for await capability in group {
                    warmed.append(capability)
                }
                return warmed
            }
        }
    }

    func pendingKindsDescription(for kinds: [MediaKind]) -> String {
        kinds.map(\.rawValue).joined(separator: ",")
    }
}

// MARK: - DeferredTasks

extension ContentViewModel {
    func makeScheduledMainActorTask(
        delay: Duration?,
        action: @escaping @MainActor (ContentViewModel) -> Void
    ) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            if let delay {
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
            } else {
                await Task.yield()
            }

            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    func replaceScheduledTask(
        _ taskKeyPath: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?>,
        delay: Duration?,
        action: @escaping @MainActor (ContentViewModel) -> Void
    ) {
        self[keyPath: taskKeyPath]?.cancel()
        self[keyPath: taskKeyPath] = makeScheduledMainActorTask(
            delay: delay,
            action: action
        )
    }

    func scheduleDeferredTask(
        _ taskKeyPath: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?>,
        action: @escaping @MainActor (ContentViewModel) -> Void
    ) {
        replaceScheduledTask(taskKeyPath, delay: nil, action: action)
    }

    func scheduleDebouncedTask(
        _ taskKeyPath: ReferenceWritableKeyPath<ContentViewModel, Task<Void, Never>?>,
        delay: Duration = .milliseconds(250),
        action: @escaping @MainActor (ContentViewModel) -> Void
    ) {
        replaceScheduledTask(taskKeyPath, delay: delay, action: action)
    }
}
