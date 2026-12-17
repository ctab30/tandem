import Foundation
import Security
import XCTest
@testable import Tandem

final class Tier2Tests: XCTestCase {

    private func fetchMCPToolNames() async throws -> [String] {
        let reqData = try XCTUnwrap(#"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}"#.data(using: .utf8))
        let rawResp = await TandemMCPServer.handleJSONRPCRequest(reqData)
        let respData = try XCTUnwrap(rawResp)
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: respData) as? [String: Any])
        let result = try XCTUnwrap(obj["result"] as? [String: Any])
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        return tools.compactMap { $0["name"] as? String }
    }

    private func callMCPTool(
        id: Int,
        name: String,
        argumentsJSON: String = "{}"
    ) async throws -> (isError: Bool, text: String) {
        let payload = #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(name)","arguments":\#(argumentsJSON)}}"#
        let reqData = try XCTUnwrap(payload.data(using: .utf8))
        let rawResp = await TandemMCPServer.handleJSONRPCRequest(reqData)
        let respData = try XCTUnwrap(rawResp)
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: respData) as? [String: Any])
        let result = try XCTUnwrap(obj["result"] as? [String: Any])
        let isError = (result["isError"] as? Bool) ?? false
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = content.first?["text"] as? String ?? ""
        return (isError, text)
    }





    func testKeychainDescribeErrorReturnsReadableMessages() {
        let authMsg = KeychainStore.describeError(errSecAuthFailed)
        XCTAssertTrue(authMsg.contains("Keychain denied access"), "Got: \(authMsg)")

        XCTAssertEqual(KeychainStore.describeError(errSecUserCanceled), "Keychain prompt canceled")
        XCTAssertEqual(KeychainStore.describeError(errSecDuplicateItem), "Duplicate Keychain entry")

        let lockedMsg = KeychainStore.describeError(errSecInteractionNotAllowed)
        XCTAssertFalse(lockedMsg.isEmpty)
        XCTAssertTrue(lockedMsg.contains("Keychain"), "Got: \(lockedMsg)")

        let unknownMsg = KeychainStore.describeError(OSStatus(999_999))
        XCTAssertFalse(unknownMsg.isEmpty)
    }

    func testMCPToolsListUsesTandemNames() async throws {
        let names = try await fetchMCPToolNames()
        let expected: Set<String> = [
            "tandem_desktop_context", "tandem_screenshot", "tandem_click", "tandem_type",
            "tandem_hotkey", "tandem_scroll", "tandem_open_app", "tandem_open_url",
            "tandem_web_search", "tandem_fetch_url"
        ]
        XCTAssertEqual(Set(names), expected)
        XCTAssertEqual(names.count, 10)
    }

    func testMCPToolsCallValidatesTandemNames() async throws {
        let res = try await callMCPTool(id: 10, name: "tandem_click")
        XCTAssertTrue(res.isError)
        XCTAssertTrue(res.text.contains("Provide `ax_id`"))
        let blocked = try await callMCPTool(id: 11, name: "tandem_open_app", argumentsJSON: #"{"app":"/tmp/evil.app"}"#)
        XCTAssertTrue(blocked.isError)
        XCTAssertTrue(blocked.text.contains("Blocked by Tandem SafetyGate"))
    }

    func testNeedsSetupRequiresKeyAndPermissions() {
        XCTAssertTrue(TandemAppDelegate.needsSetup(
            hasOpenRouterKey: false, hasMicrophone: true, hasAccessibility: true, hasScreenRecording: true, hasAudioCapture: true
        ))
        XCTAssertFalse(TandemAppDelegate.needsSetup(
            hasOpenRouterKey: true, hasMicrophone: true, hasAccessibility: true, hasScreenRecording: true, hasAudioCapture: true
        ))
        // Audio Capture is optional (echo cancellation only) and must not block setup.
        XCTAssertFalse(TandemAppDelegate.needsSetup(
            hasOpenRouterKey: true, hasMicrophone: true, hasAccessibility: true, hasScreenRecording: true, hasAudioCapture: false
        ))
    }
}
