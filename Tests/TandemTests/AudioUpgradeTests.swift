import AVFoundation
import Foundation
import os
import XCTest
@testable import Tandem

final class AudioUpgradeTests: XCTestCase {

    // MARK: - 1. Tri-State TranscriptionOutcome & Cloud Parsing

    func testTranscriptionOutcomeAndCloudResponseParsing() throws {
        // Explicit Equatable / Sendable case distinction
        XCTAssertEqual(TranscriptionOutcome.text("open Safari", latencyMs: 120), .text("open Safari", latencyMs: 120))
        XCTAssertNotEqual(TranscriptionOutcome.emptySilence(latencyMs: 80), .unavailable)
        XCTAssertNotEqual(TranscriptionOutcome.emptySilence(latencyMs: 80), .text("", latencyMs: 80))

        // Real transcript -> .text
        let realJSON = try XCTUnwrap(#"{"text": "  Open YouTube  "}"#.data(using: .utf8))
        XCTAssertEqual(
            TranscriptCleaner.parseTranscriptionOutcome(realJSON, latencyMs: 145),
            .text("Open YouTube", latencyMs: 145)
        )
        XCTAssertEqual(TranscriptCleaner.parseTranscriptionResponse(realJSON), "Open YouTube")

        // Empty / punctuation-only / classic Whisper silence hallucinations -> .emptySilence (NOT .unavailable)
        for sample in ["", "   ", ".", "Thank you.", "thanks for watching!", "you", "bye", "MBC"] {
            let payload = try JSONSerialization.data(withJSONObject: ["text": sample])
            XCTAssertEqual(
                TranscriptCleaner.parseTranscriptionOutcome(payload, latencyMs: 92),
                .emptySilence(latencyMs: 92),
                "Expected .emptySilence for '\(sample)'"
            )
            XCTAssertNil(TranscriptCleaner.parseTranscriptionResponse(payload))
        }

        // Malformed JSON or missing "text" key -> .unavailable
        let malformed = try XCTUnwrap("not json".data(using: .utf8))
        let missingKey = try XCTUnwrap(#"{"error": "rate_limited"}"#.data(using: .utf8))
        XCTAssertEqual(TranscriptCleaner.parseTranscriptionOutcome(malformed, latencyMs: 50), .unavailable)
        XCTAssertEqual(TranscriptCleaner.parseTranscriptionOutcome(missingKey, latencyMs: 50), .unavailable)
    }



    func testBilabialSoundClassAndGatedWakeNearMisses() {
        XCTAssertTrue(WakeAndSTTManager.matchesWakeToken("tandom", wakeWord: "tandem"))
        XCTAssertTrue(WakeAndSTTManager.matchesWakeToken("parker", wakeWord: "barker"))
        XCTAssertNil(WakeAndSTTManager.extractAfterWakeWord(in: "check my random plan", wakeWord: "tandem"))
        XCTAssertEqual(
            WakeAndSTTManager.extractAfterWakeWord(in: "hey tandom open youtube", wakeWord: "tandem"),
            "open youtube"
        )
        XCTAssertNil(WakeAndSTTManager.extractAfterWakeWord(in: "random went home", wakeWord: "tandem"))
        XCTAssertNil(WakeAndSTTManager.extractAfterWakeWord(in: "please check earlier now", wakeWord: "Eleanor"))
    }



    // MARK: - 3. Earlybird Dormant Wake Bias Tokenizer Helper

    func testEarlybirdTokenizerWakeBiasTokenIDs() {
        let tokenizer = EarlybirdTokenizer(idToToken: [
            "<unk>", "<s>", "</s>", "▁tandem", "▁Tan", "dem", "▁b", "s", "<0x42>", "▁open"
        ])
        let ids = tokenizer.wakeBiasTokenIDs(for: "Tandem")
        XCTAssertTrue(ids.contains(3))
        XCTAssertTrue(ids.contains(4))
        XCTAssertTrue(ids.contains(5))
        XCTAssertFalse(ids.contains(0))
        XCTAssertFalse(ids.contains(1))
        XCTAssertFalse(ids.contains(2))
        XCTAssertFalse(ids.contains(6)) // single-letter piece skipped
        XCTAssertFalse(ids.contains(7)) // single-letter piece skipped
        XCTAssertFalse(ids.contains(8)) // byte fallback skipped
        XCTAssertFalse(ids.contains(9))
        XCTAssertTrue(tokenizer.wakeBiasTokenIDs(for: "   ").isEmpty)
        XCTAssertEqual(EarlybirdStream.dormantWakeLogitBias, 1.25, accuracy: 0.0001)
    }

    // MARK: - 4. SoundCuePlayer Cues

    func testSoundCuePlayerIncludesNewEarconCases() {
        let allCues = Set(SoundCuePlayer.Cue.allCases)
        let expected: Set<SoundCuePlayer.Cue> = [.wake, .done, .confirm, .abort, .noted, .sleep, .tick]
        XCTAssertEqual(allCues, expected)
    }

    // MARK: - 5. SmartTurnController Trusted Redirect Host Allowlist & SHA-256

    func testSmartTurnTrustedDownloadURLAndSHA256Verification() throws {
        let allowed = [
            "https://huggingface.co/aufklarer/Smart-Turn-v3.2-CoreML/resolve/main/smart_turn.mlmodelc/model.mil",
            "https://cdn-lfs.huggingface.co/repos/abc/weight.bin",
            "https://cdn-lfs-us-1.huggingface.co/repos/abc/weight.bin",
            "https://cdn-lfs.hf.co/repos/abc/weight.bin",
            "https://cas-bridge.xethub.hf.co/xet-bridge-us/abc",
            "https://hf.co/aufklarer/Smart-Turn-v3.2-CoreML"
        ]
        for raw in allowed {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertTrue(SmartTurnController.isTrustedDownloadURL(url), "Expected trusted URL: \(raw)")
        }

        let rejected = [
            "http://huggingface.co/aufklarer/Smart-Turn-v3.2-CoreML",
            "https://evilhuggingface.co/weight.bin",
            "https://huggingface.co.evil.com/weight.bin",
            "https://evilhf.co/weight.bin",
            "https://example.com/weight.bin",
            "https://huggingface.co./weight.bin",
            "https://user:pass@huggingface.co/weight.bin",
            "https://huggingface.co:8443/weight.bin",
            "file:///tmp/weight.bin"
        ]
        for raw in rejected {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(SmartTurnController.isTrustedDownloadURL(url), "Expected rejected URL: \(raw)")
        }
        XCTAssertFalse(SmartTurnController.isTrustedDownloadURL(nil))
        XCTAssertEqual(SmartTurnController.modelFileURLs.count, 4)
        XCTAssertEqual(SmartTurnController.pinnedRevision, "75f069717f500947195fa1945c46ddb472559cff")
        XCTAssertTrue(SmartTurnController.requireVerifiedSHA256)
        XCTAssertTrue(SmartTurnController.modelRelativeFiles.allSatisfy {
            SmartTurnController.expectedFileSHA256s[$0]?.count == 64
        })

        // SHA-256 helper: matches valid digest, fails closed on mismatch, handles unpinned flag
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("smart-turn-sha-test-\(UUID().uuidString).bin")
        try Data("abc".utf8).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let abcDigest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertEqual(try SmartTurnController.sha256Hex(ofFileAt: tmp), abcDigest)
        XCTAssertTrue(try SmartTurnController.verifyFileSHA256(
            at: tmp,
            relativePath: "model.mil",
            expectedDigests: ["model.mil": abcDigest],
            requirePinned: true
        ))
        XCTAssertThrowsError(try SmartTurnController.verifyFileSHA256(
            at: tmp,
            relativePath: "model.mil",
            expectedDigests: ["model.mil": String(repeating: "0", count: 64)],
            requirePinned: false
        ))
        XCTAssertFalse(try SmartTurnController.verifyFileSHA256(
            at: tmp,
            relativePath: "model.mil",
            expectedDigests: ["model.mil": ""],
            requirePinned: false
        ))
        XCTAssertThrowsError(try SmartTurnController.verifyFileSHA256(
            at: tmp,
            relativePath: "model.mil",
            expectedDigests: ["model.mil": ""],
            requirePinned: true
        ))
    }


    func testParakeetWindowTitleVocabularyExtraction() {
        let title = "ZebraProject — WakeAndSTTManager.swift · API HTTP JSON Home Settings Inbox — Northwind — Brave"
        let terms = ParakeetLocalSTT.extractWindowTitleTerms(from: title)
        XCTAssertEqual(terms, ["Northwind", "WakeAndSTTManager", "ZebraProject"])

        // Secret tokens, stopwords, short all-caps acronyms, and blocked words are omitted; deduplicated & sorted
        let secretTitle = "AcmeCorp acmecorp Password API key " + "sk-ant-" + "api03-abcdefghijklmnop123456 9f86d081884c"
        let secretTerms = ParakeetLocalSTT.extractWindowTitleTerms(from: secretTitle)
        XCTAssertEqual(secretTerms, ["AcmeCorp"])

        // Capped at 10 sorted terms
        let manyTitle = "Mike Lima Kilo Juliet India Hotel Golf Foxtrot Echo Delta Charlie Bravo Alpha"
        let capped = ParakeetLocalSTT.extractWindowTitleTerms(from: manyTitle)
        XCTAssertEqual(capped.count, 10)
        XCTAssertEqual(capped, capped.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })

        // Leftover "Skydive" removed from default vocabulary
        let vocab = ParakeetLocalSTT.extractVocabularyStrings(
            wakeWord: "tandem",
            memorySnippet: nil,
            frontmostApp: "Cursor",
            maxTerms: 48,
            windowTitle: title
        )
        XCTAssertFalse(vocab.contains("Skydive"))
        XCTAssertTrue(vocab.contains("WakeAndSTTManager"))
        XCTAssertTrue(vocab.contains("Northwind"))

        // Cloud context prompt includes window-title extra terms inside the compact limit
        let prompt = TranscriptCleaner.buildContextPrompt(
            wakeWord: "tandem",
            memorySnippet: nil,
            frontmostApp: "Cursor",
            extraTerms: terms
        )
        XCTAssertTrue(prompt.contains("WakeAndSTTManager"))
        XCTAssertTrue(prompt.contains("Northwind"))
    }



    func testWakeWordInsideOrAtEndOfCommandIsPreserved() {
        // Explicit wake + trailing self-reference ("Hi, this is Tandem") must NOT wipe the command to empty
        XCTAssertEqual(
            WakeAndSTTManager.extractAfterWakeWord(
                in: "Tandem, open WhatsApp and message my Dad saying Hi, this is Tandem.",
                wakeWord: "tandem"
            ),
            "open WhatsApp and message my Dad saying Hi, this is Tandem"
        )
        XCTAssertEqual(
            WakeAndSTTManager.extractAfterWakeWord(
                in: "Hey Tandem, I'm Tandem.",
                wakeWord: "tandem"
            ),
            "I'm Tandem"
        )
        XCTAssertEqual(
            WakeAndSTTManager.extractAfterWakeWord(
                in: "Tandem, open WhatsApp, thanks Tandem.",
                wakeWord: "tandem"
            ),
            "open WhatsApp, thanks Tandem"
        )
        // Punctuation before wake word still wakes normally
        XCTAssertEqual(
            WakeAndSTTManager.extractAfterWakeWord(
                in: "What is it? Tandem, open YouTube",
                wakeWord: "tandem"
            ),
            "open YouTube"
        )
        // Open-session non-address self-reference does NOT trigger direct-address wake trim
        XCTAssertNil(
            WakeAndSTTManager.extractAfterWakeWord(
                in: "open WhatsApp and message my Dad saying Hi, this is Tandem.",
                wakeWord: "tandem",
                requireDirectAddress: true
            )
        )
        XCTAssertEqual(
            WakeAndSTTManager.extractActiveCommand(
                fullText: "open WhatsApp and message my Dad saying Hi, this is Tandem",
                wakeWord: "tandem",
                capturedViaWakeWord: false,
                baseline: ""
            ),
            "open WhatsApp and message my Dad saying Hi, this is Tandem"
        )
        // Parakeet / Cloud single-utterance cleanup keeps the full command even with a trailing or misheard leading wake word
        XCTAssertEqual(
            TranscriptCleaner.cleanCloudTranscript(
                "Tandem, open WhatsApp and message my Dad saying Hi, this is Tandem.",
                wakeWord: "tandem",
                capturedViaWakeWord: true
            ),
            "open WhatsApp and message my Dad saying Hi, this is Tandem"
        )
        XCTAssertEqual(
            TranscriptCleaner.cleanCloudTranscript(
                "Tandem, open WhatsApp and message my friend Tandem.",
                wakeWord: "tandem",
                capturedViaWakeWord: true
            ),
            "open WhatsApp and message my friend Tandem"
        )
        XCTAssertEqual(
            TranscriptCleaner.cleanCloudTranscript(
                "Tandem, open WhatsApp, thanks Tandem.",
                wakeWord: "tandem",
                capturedViaWakeWord: true
            ),
            "open WhatsApp, thanks Tandem"
        )
        XCTAssertEqual(
            TranscriptCleaner.cleanCloudTranscript(
                "Ansonsten, open WhatsApp and message my Dad saying Hi, this is Tandem.",
                wakeWord: "tandem",
                capturedViaWakeWord: true
            ),
            "Ansonsten, open WhatsApp and message my Dad saying Hi, this is Tandem."
        )
        XCTAssertEqual(
            TranscriptCleaner.cleanCloudTranscript(
                "open WhatsApp and message my Dad saying Hi, this is Tandem.",
                wakeWord: "tandem",
                capturedViaWakeWord: false
            ),
            "open WhatsApp and message my Dad saying Hi, this is Tandem."
        )
        // Bare wake word and multi-word custom wake word still behave cleanly
        XCTAssertEqual(
            TranscriptCleaner.cleanCloudTranscript("Hey Tandem.", wakeWord: "tandem", capturedViaWakeWord: true),
            ""
        )
        XCTAssertEqual(
            TranscriptCleaner.cleanCloudTranscript("Hey Eleanor, open YouTube.", wakeWord: "Hey Eleanor", capturedViaWakeWord: true),
            "open YouTube"
        )
    }
}
