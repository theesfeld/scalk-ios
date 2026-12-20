// SPDX-License-Identifier: LicenseRef-MITNC-1.0
// Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> — scalk for iOS & iPadOS

import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif

/// User-selectable acoustic tactile key-click profile.
/// Uses `AVAudioSession.Category.ambient` so sounds automatically mix with other audio,
/// strictly honor the hardware Silent Switch, and never interrupt or duck background playback.
public enum ScalkKeySoundMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case glass
    case mechanical

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .glass: "Glass"
        case .mechanical: "Mechanical"
        }
    }

    public var summaryText: String {
        switch self {
        case .off:
            "Key click sounds are muted."
        case .glass:
            "Crisp, whisper-quiet Liquid Glass micro-taps that honor the Silent Switch."
        case .mechanical:
            "Tactile low-profile mechanical key clicks that honor the Silent Switch."
        }
    }
}

/// Procedural, zero-asset low-latency audio engine for tactile keypad micro-transients (<12 ms).
/// Synthesizes short PCM buffers lazily on first use and releases DSP threads when muted or backgrounded.
@MainActor
public final class SoundEngine {
    public private(set) var mode: ScalkKeySoundMode

    private enum SoundKind: CaseIterable, Hashable {
        case digit
        case `operator`
        case space
        case equals
        case utility
        case scrubTick
        case error
    }

    private struct CacheKey: Hashable {
        let mode: ScalkKeySoundMode
        let kind: SoundKind
    }

    #if canImport(AVFoundation)
    private static let sampleRate: Double = 44_100.0
    private static let voiceCount: Int = 3

    private var engine: AVAudioEngine?
    private var playerNodes: [AVAudioPlayerNode] = []
    private var nextVoiceIndex: Int = 0
    private var format: AVAudioFormat?
    private var bufferCache: [CacheKey: AVAudioPCMBuffer] = [:]
    private var isSessionConfigured: Bool = false
    private var isGraphConfigured: Bool = false
    private var observersInstalled: Bool = false
    private nonisolated(unsafe) var observerTokens: [NSObjectProtocol] = []
    #endif

    public init(mode: ScalkKeySoundMode = .off) {
        self.mode = mode
    }

    deinit {
        #if canImport(AVFoundation)
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
        }
        #endif
    }

    /// Updates the active key-click sound profile. Switching to `.off` immediately halts the engine
    /// and deactivates the audio session cleanly.
    public func setMode(_ mode: ScalkKeySoundMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        if mode == .off {
            stop()
            #if canImport(AVFoundation)
            deactivateAudioSessionIfNeeded()
            #endif
        }
    }

    /// Lightweight pre-warm hook on touch-down to eliminate cold-start audio latency.
    public func prepare() {
        guard mode != .off else { return }
        #if canImport(AVFoundation)
        _ = ensureEngineRunning()
        #endif
    }

    /// Stops the underlying audio engine and releases playback voices cleanly.
    public func stop() {
        #if canImport(AVFoundation)
        for node in playerNodes {
            if node.isPlaying {
                node.stop()
            }
        }
        if let engine, engine.isRunning {
            engine.stop()
        }
        #endif
    }

    /// Crisp tactile tap for digits (`0`–`9`, `.`, `/`).
    public func playDigit() {
        play(.digit)
    }

    /// Deeper tactile click for prefix operators (`×`, `÷`, `+`, `−`, `^`).
    public func playOperator() {
        play(.operator)
    }

    /// Stabilized low thumb tap for the dedicated Space (`␣`) key.
    public func playSpace() {
        play(.space)
    }

    /// Firm harmonic click for Evaluate (`=`).
    public func playEquals() {
        play(.equals)
    }

    /// Subtle light click for utility pills, parens, and toolbar controls.
    public func playUtility() {
        play(.utility)
    }

    /// Ultra-short micro-detent tick for live number scrubbing and pickers.
    public func playScrubTick() {
        play(.scrubTick)
    }

    /// Muted low damped thud for syntax or evaluation errors.
    public func playError() {
        play(.error)
    }

    // MARK: - Playback Pipeline

    private func play(_ kind: SoundKind) {
        let activeMode = mode
        guard activeMode != .off else { return }
        #if canImport(AVFoundation)
        guard let buffer = cachedBuffer(for: kind, mode: activeMode) else { return }
        guard ensureEngineRunning(), !playerNodes.isEmpty else { return }

        let voice = playerNodes[nextVoiceIndex]
        nextVoiceIndex = (nextVoiceIndex + 1) % playerNodes.count

        voice.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !voice.isPlaying {
            voice.play()
        }
        #endif
    }

    #if canImport(AVFoundation)
    private func configureAudioSessionIfNeeded() -> Bool {
        if isSessionConfigured { return true }
        #if os(iOS) || os(tvOS) || os(visionOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient)
            try session.setActive(true, options: [])
            isSessionConfigured = true
            return true
        } catch {
            return false
        }
        #else
        isSessionConfigured = true
        return true
        #endif
    }

    private func deactivateAudioSessionIfNeeded() {
        #if os(iOS) || os(tvOS) || os(visionOS)
        guard isSessionConfigured else { return }
        isSessionConfigured = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #else
        isSessionConfigured = false
        #endif
    }

    private func ensureFormat() -> AVAudioFormat? {
        if let format { return format }
        let created = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1)
        self.format = created
        return created
    }

    private func ensureEngineRunning() -> Bool {
        guard configureAudioSessionIfNeeded(),
              let pcmFormat = ensureFormat()
        else {
            return false
        }

        installObserversIfNeeded()

        let audioEngine: AVAudioEngine
        if let existing = engine {
            audioEngine = existing
        } else {
            audioEngine = AVAudioEngine()
            engine = audioEngine
            isGraphConfigured = false
        }

        if !isGraphConfigured {
            for oldNode in playerNodes {
                oldNode.stop()
                audioEngine.detach(oldNode)
            }
            playerNodes.removeAll(keepingCapacity: true)

            for _ in 0..<Self.voiceCount {
                let node = AVAudioPlayerNode()
                audioEngine.attach(node)
                audioEngine.connect(node, to: audioEngine.mainMixerNode, format: pcmFormat)
                playerNodes.append(node)
            }
            audioEngine.mainMixerNode.outputVolume = 1.0
            audioEngine.prepare()
            isGraphConfigured = true
        }

        if !audioEngine.isRunning {
            do {
                try audioEngine.start()
            } catch {
                isGraphConfigured = false
                isSessionConfigured = false
                return false
            }
        }
        return true
    }

    private func installObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true

        let center = NotificationCenter.default
        let configToken = center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleConfigurationChange()
            }
        }
        observerTokens.append(configToken)

        #if os(iOS) || os(tvOS) || os(visionOS)
        let interruptionToken = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleAudioSessionInterruption(rawType: rawType)
            }
        }
        observerTokens.append(interruptionToken)

        let mediaResetToken = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleMediaServicesReset()
            }
        }
        observerTokens.append(mediaResetToken)
        #endif

        #if canImport(UIKit)
        let bgToken = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stop()
                self?.deactivateAudioSessionIfNeeded()
            }
        }
        observerTokens.append(bgToken)
        #endif
    }

    private func handleConfigurationChange() {
        stop()
        isGraphConfigured = false
        isSessionConfigured = false
    }

    #if os(iOS) || os(tvOS) || os(visionOS)
    private func handleAudioSessionInterruption(rawType: UInt?) {
        guard let rawType,
              let type = AVAudioSession.InterruptionType(rawValue: rawType)
        else {
            stop()
            isGraphConfigured = false
            isSessionConfigured = false
            return
        }
        switch type {
        case .began:
            stop()
            isGraphConfigured = false
            isSessionConfigured = false
        case .ended:
            isGraphConfigured = false
            isSessionConfigured = false
        @unknown default:
            stop()
            isGraphConfigured = false
            isSessionConfigured = false
        }
    }

    private func handleMediaServicesReset() {
        stop()
        playerNodes.removeAll(keepingCapacity: false)
        engine = nil
        format = nil
        bufferCache.removeAll(keepingCapacity: false)
        isGraphConfigured = false
        isSessionConfigured = false
    }
    #endif

    // MARK: - Procedural Micro-Transient Synthesis (<12 ms PCM Buffers)

    private func cachedBuffer(for kind: SoundKind, mode: ScalkKeySoundMode) -> AVAudioPCMBuffer? {
        guard mode != .off else { return nil }
        let key = CacheKey(mode: mode, kind: kind)
        if let existing = bufferCache[key] {
            return existing
        }
        guard let synthesized = synthesizeBuffer(for: kind, mode: mode) else {
            return nil
        }
        bufferCache[key] = synthesized
        return synthesized
    }

    private func synthesizeBuffer(for kind: SoundKind, mode: ScalkKeySoundMode) -> AVAudioPCMBuffer? {
        guard let pcmFormat = ensureFormat() else { return nil }

        let spec = transientSpec(for: kind, mode: mode)
        // Hard-cap duration strictly under 12 ms (11.5 ms max = 507 frames @ 44.1 kHz).
        let clampedMs = min(max(spec.durationMs, 3.0), 11.5)
        let frameCount = AVAudioFrameCount((clampedMs / 1000.0) * Self.sampleRate)
        guard frameCount > 8,
              let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0]
        else {
            return nil
        }
        buffer.frameLength = frameCount

        let sr = Self.sampleRate
        let twoPi = 2.0 * Double.pi
        let totalSamples = Int(frameCount)
        let attackSamples = max(1, Int((spec.attackMs / 1000.0) * sr))
        let fadeOutSamples = max(8, Int(0.0012 * sr))

        var rngState: UInt32 = spec.noiseSeed
        var prevNoise: Double = 0.0

        for i in 0..<totalSamples {
            let t = Double(i) / sr

            // Smooth attack ramp eliminates start-of-buffer DC click
            let attackEnv: Double = i < attackSamples
                ? 0.5 * (1.0 - cos(Double.pi * Double(i) / Double(attackSamples)))
                : 1.0

            // Exponential tone decay + cosine tail fade to guarantee exact 0.0 endpoint
            let toneDecay = exp(-t / (spec.toneDecayMs / 1000.0))
            let tailIndex = totalSamples - 1 - i
            let tailEnv: Double = tailIndex < fadeOutSamples
                ? 0.5 * (1.0 - cos(Double.pi * Double(tailIndex) / Double(fadeOutSamples)))
                : 1.0

            // Primary body & harmonic overtone (subtle downward pitch drop simulates tactile membrane)
            let pitchSweep = 1.0 + spec.pitchDrop * exp(-t / 0.0015)
            let phase1 = twoPi * spec.primaryHz * pitchSweep * t
            let phase2 = twoPi * spec.secondaryHz * t
            let tonal = sin(phase1) * spec.primaryWeight + sin(phase2) * spec.secondaryWeight

            // Short high-passed micro-impulse for crisp tactile attack
            let rawNoise = nextDeterministicNoise(&rngState)
            let hpNoise = rawNoise - 0.82 * prevNoise
            prevNoise = rawNoise
            let impulseEnv = exp(-t / (spec.noiseDecayMs / 1000.0))
            let noiseComponent = hpNoise * spec.noiseWeight * impulseEnv

            let sample = (tonal * toneDecay + noiseComponent) * attackEnv * tailEnv * spec.gain
            channel[i] = Float(min(max(sample, -0.92), 0.92))
        }

        return buffer
    }

    private struct TransientSpec {
        let durationMs: Double
        let attackMs: Double
        let primaryHz: Double
        let secondaryHz: Double
        let primaryWeight: Double
        let secondaryWeight: Double
        let toneDecayMs: Double
        let pitchDrop: Double
        let noiseWeight: Double
        let noiseDecayMs: Double
        let gain: Double
        let noiseSeed: UInt32
    }

    private func transientSpec(for kind: SoundKind, mode: ScalkKeySoundMode) -> TransientSpec {
        switch mode {
        case .off, .glass:
            switch kind {
            case .digit:
                return TransientSpec(
                    durationMs: 7.5, attackMs: 0.35,
                    primaryHz: 1960, secondaryHz: 3920,
                    primaryWeight: 0.82, secondaryWeight: 0.24,
                    toneDecayMs: 1.85, pitchDrop: 0.06,
                    noiseWeight: 0.22, noiseDecayMs: 0.65,
                    gain: 0.22, noiseSeed: 0x1A2B_3C4D
                )
            case .operator:
                return TransientSpec(
                    durationMs: 8.5, attackMs: 0.35,
                    primaryHz: 1580, secondaryHz: 3160,
                    primaryWeight: 0.84, secondaryWeight: 0.26,
                    toneDecayMs: 2.15, pitchDrop: 0.08,
                    noiseWeight: 0.24, noiseDecayMs: 0.70,
                    gain: 0.25, noiseSeed: 0x2B3C_4D5E
                )
            case .space:
                return TransientSpec(
                    durationMs: 7.5, attackMs: 0.40,
                    primaryHz: 1260, secondaryHz: 2520,
                    primaryWeight: 0.88, secondaryWeight: 0.18,
                    toneDecayMs: 1.95, pitchDrop: 0.07,
                    noiseWeight: 0.18, noiseDecayMs: 0.60,
                    gain: 0.21, noiseSeed: 0x3C4D_5E6F
                )
            case .equals:
                return TransientSpec(
                    durationMs: 11.0, attackMs: 0.40,
                    primaryHz: 1320, secondaryHz: 1980,
                    primaryWeight: 0.72, secondaryWeight: 0.46,
                    toneDecayMs: 2.85, pitchDrop: 0.05,
                    noiseWeight: 0.22, noiseDecayMs: 0.75,
                    gain: 0.27, noiseSeed: 0x4D5E_6F70
                )
            case .utility:
                return TransientSpec(
                    durationMs: 6.5, attackMs: 0.30,
                    primaryHz: 2340, secondaryHz: 4680,
                    primaryWeight: 0.85, secondaryWeight: 0.16,
                    toneDecayMs: 1.50, pitchDrop: 0.05,
                    noiseWeight: 0.16, noiseDecayMs: 0.55,
                    gain: 0.17, noiseSeed: 0x5E6F_7081
                )
            case .scrubTick:
                return TransientSpec(
                    durationMs: 4.5, attackMs: 0.25,
                    primaryHz: 2820, secondaryHz: 5100,
                    primaryWeight: 0.85, secondaryWeight: 0.14,
                    toneDecayMs: 0.95, pitchDrop: 0.04,
                    noiseWeight: 0.14, noiseDecayMs: 0.40,
                    gain: 0.13, noiseSeed: 0x6F70_8192
                )
            case .error:
                return TransientSpec(
                    durationMs: 11.5, attackMs: 0.50,
                    primaryHz: 420, secondaryHz: 595,
                    primaryWeight: 0.75, secondaryWeight: 0.45,
                    toneDecayMs: 3.30, pitchDrop: 0.12,
                    noiseWeight: 0.12, noiseDecayMs: 0.80,
                    gain: 0.24, noiseSeed: 0x7081_92A3
                )
            }

        case .mechanical:
            switch kind {
            case .digit:
                return TransientSpec(
                    durationMs: 8.0, attackMs: 0.20,
                    primaryHz: 520, secondaryHz: 2640,
                    primaryWeight: 0.68, secondaryWeight: 0.36,
                    toneDecayMs: 1.95, pitchDrop: 0.18,
                    noiseWeight: 0.62, noiseDecayMs: 0.85,
                    gain: 0.26, noiseSeed: 0x91A2_B3C4
                )
            case .operator:
                return TransientSpec(
                    durationMs: 9.0, attackMs: 0.20,
                    primaryHz: 440, secondaryHz: 2240,
                    primaryWeight: 0.72, secondaryWeight: 0.34,
                    toneDecayMs: 2.25, pitchDrop: 0.20,
                    noiseWeight: 0.66, noiseDecayMs: 0.95,
                    gain: 0.28, noiseSeed: 0xA2B3_C4D5
                )
            case .space:
                return TransientSpec(
                    durationMs: 10.5, attackMs: 0.25,
                    primaryHz: 290, secondaryHz: 1680,
                    primaryWeight: 0.82, secondaryWeight: 0.26,
                    toneDecayMs: 2.70, pitchDrop: 0.24,
                    noiseWeight: 0.54, noiseDecayMs: 1.05,
                    gain: 0.29, noiseSeed: 0xB3C4_D5E6
                )
            case .equals:
                return TransientSpec(
                    durationMs: 11.0, attackMs: 0.20,
                    primaryHz: 360, secondaryHz: 2480,
                    primaryWeight: 0.78, secondaryWeight: 0.42,
                    toneDecayMs: 2.85, pitchDrop: 0.22,
                    noiseWeight: 0.72, noiseDecayMs: 1.10,
                    gain: 0.30, noiseSeed: 0xC4D5_E6F7
                )
            case .utility:
                return TransientSpec(
                    durationMs: 7.0, attackMs: 0.20,
                    primaryHz: 640, secondaryHz: 2940,
                    primaryWeight: 0.62, secondaryWeight: 0.34,
                    toneDecayMs: 1.65, pitchDrop: 0.16,
                    noiseWeight: 0.50, noiseDecayMs: 0.75,
                    gain: 0.21, noiseSeed: 0xD5E6_F708
                )
            case .scrubTick:
                return TransientSpec(
                    durationMs: 4.5, attackMs: 0.18,
                    primaryHz: 820, secondaryHz: 3280,
                    primaryWeight: 0.50, secondaryWeight: 0.38,
                    toneDecayMs: 1.00, pitchDrop: 0.12,
                    noiseWeight: 0.44, noiseDecayMs: 0.50,
                    gain: 0.16, noiseSeed: 0xE6F7_0819
                )
            case .error:
                return TransientSpec(
                    durationMs: 11.5, attackMs: 0.35,
                    primaryHz: 215, secondaryHz: 318,
                    primaryWeight: 0.84, secondaryWeight: 0.42,
                    toneDecayMs: 3.40, pitchDrop: 0.15,
                    noiseWeight: 0.26, noiseDecayMs: 1.00,
                    gain: 0.26, noiseSeed: 0xF708_192A
                )
            }
        }
    }

    /// Deterministic xorshift32 PRNG in `[-1.0, 1.0]` for consistent tactile switch transients.
    private func nextDeterministicNoise(_ state: inout UInt32) -> Double {
        var x = state == 0 ? 0x1234_5678 : state
        x ^= x << 13
        x ^= x >> 17
        x ^= x << 5
        state = x
        let normalized = Double(x) / Double(UInt32.max)
        return normalized * 2.0 - 1.0
    }
    #endif
}
