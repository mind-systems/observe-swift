# init: add headers param

**Date:** 2026-06-27
**Source:** conversation context

## Key Findings

- `Observe.init()` in `Sources/Observe/Public/API.swift` takes `endpoint`, `resource`, `onError` — no `headers` parameter.
- `URLSessionExporter` builds `URLRequest` and sets only `Content-Type: application/json` — no injection point for additional headers.
- Needed to send `Authorization: Basic …` to Alloy's authenticated OTLP endpoint.
- `Content-Type` must always be set and cannot be overridden by custom headers.

## Details

### Files to edit

**`Sources/Observe/Public/API.swift`** — add `headers` to `init()`:

```swift
public func init(
    endpoint: URL,
    resource: [String: String],
    headers: [String: String] = [:],   // add this
    onError: ((Error) -> Void)? = nil
) async throws
```

Pass `headers` through to wherever `URLSessionExporter` is constructed.

**`Sources/Observe/Export/URLSessionExporter.swift`** (or equivalent) — store and apply headers:

```swift
struct URLSessionExporter: Exporter {
    let endpoint: URL
    let customHeaders: [String: String]

    func export(_ payload: Data) async throws {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        // Apply custom headers first
        for (key, value) in customHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        // Content-Type always set last — cannot be overridden
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = payload
        // ... existing URLSession call
    }
}
```

### Guard conditions

- `Content-Type: application/json` always set last in `URLRequest` — custom headers cannot override it.
- Empty `headers` dict → no-op, behavior identical to today. Default is `[:]`.
- The `Exporter` protocol seam: if `URLSessionExporter` is the only built-in exporter and hosts can inject their own, the `headers` param applies only to `URLSessionExporter`. Host-injected exporters handle their own auth.
- Call sites in tests using the existing `init()` signature continue to compile — `headers` has a default value.

### Verification

Extend `PublicSurfaceTests` or add a dedicated test using a mock exporter:

```swift
func testCustomHeadersSentWithOTLP() async throws {
    var capturedHeaders: [String: String] = [:]
    // Use mock exporter that captures URLRequest headers
    
    try await Observe.init(
        endpoint: URL(string: "http://localhost:4318/v1/logs")!,
        resource: ["project": "test", "service.name": "test"],
        headers: ["Authorization": "Basic dXNlcjpwYXNz"]
    )
    log("test", level: .info)
    await flush()
    
    XCTAssertEqual(capturedHeaders["Authorization"], "Basic dXNlcjpwYXNz")
    XCTAssertEqual(capturedHeaders["Content-Type"], "application/json")
}
```
