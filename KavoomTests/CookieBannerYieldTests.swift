import Testing
@testable import Kavoom

/// Autoconsent's detection is run in chunks, giving the page's thread back between them, so a page scrolling meanwhile
/// doesn't stall (measured on Amazon's product page, 2026-12-08).
struct CookieBannerYieldTests {
    @Test func theBundledEngineHasTheLineThatIsRunInChunks() {
        let engine = CookieBanners.resource("autoconsent.playwright", "js")
        #expect(!engine.isEmpty)
        // If a newer Autoconsent words it another way, this fails: look at the engine again for what to run in chunks.
        #expect(engine.contains(CookieBanners.detectionLine))
        let chunked = CookieBanners.yielding(engine)
        #expect(!chunked.contains(CookieBanners.detectionLine))
        #expect(chunked.contains("setTimeout(resolve, 0)"))
        #expect(CookieBanners.source(engine: engine).contains("slice(at, at + \(CookieBanners.detectionChunk))"))
    }
}
