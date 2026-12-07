#if os(Linux)
  import FoundationNetworking
  import Testing

  @testable import HashiCorpVaultReader

  @Suite("URLSessionConfiguration vault Tests")
  struct URLSessionConfigurationVaultTests {
    @Test("vault closes connections after each request")
    func test_vault_closesConnectionsAfterEachRequest() {
      // GIVEN/WHEN: The default Vault URL session configuration
      let sut = URLSessionConfiguration.vault

      // THEN: Requests ask the server to close the connection
      #expect(sut.httpAdditionalHeaders?["Connection"] as? String == "close")
    }
  }
#endif
