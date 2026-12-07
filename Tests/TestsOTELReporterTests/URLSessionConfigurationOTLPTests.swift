#if os(Linux)
  import FoundationNetworking
  import Testing

  @testable import TestsOTELReporter

  @Suite("URLSessionConfiguration otlpExport Tests")
  struct URLSessionConfigurationOTLPTests {
    @Test("otlpExport closes connections after each request")
    func test_otlpExport_closesConnectionsAfterEachRequest() {
      // GIVEN/WHEN: The default OTLP export URL session configuration
      let sut = URLSessionConfiguration.otlpExport

      // THEN: Requests ask the server to close the connection
      #expect(sut.httpAdditionalHeaders?["Connection"] as? String == "close")
    }
  }
#endif
