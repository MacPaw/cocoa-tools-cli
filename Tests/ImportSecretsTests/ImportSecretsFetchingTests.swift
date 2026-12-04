import Foundation
import SecretsInterface
import Testing

@testable import ImportSecrets
@testable import Shell

@Suite("ImportSecrets Fetching Tests")
struct ImportSecretsFetchingTests {
  private enum TestError: Error { case dataConversionFailed }

  // MARK: - Helper Methods
  private static func buildProviders(
    opCLIMock: MockOnePasswordCLI,
    fakeProviderFetcher: ImportSecrets.Providers.FakeProvider.Fetcher,
    hashicorpVaultReaderMock: MockHashiCorpVaultReaderProtocol = .init(),
  ) -> [any SecretProviderProtocol] {
    [
      ImportSecrets.Providers.OnePassword(fetcher: .init(onePasswordCLI: opCLIMock)),
      ImportSecrets.Providers.FakeProvider(fetcher: fakeProviderFetcher),
    ]
  }

  var opCLIMock: MockOnePasswordCLI = .init()
  var fakeProviderFetcher: ImportSecrets.Providers.FakeProvider.Fetcher = .init()

  private func buildConfiguration(
    includeSecrets: [String]? = .none,
    removeSecrets: [String]? = .none,
    opCLIMock: MockOnePasswordCLI? = .none,
    fakeProviderFetcher: ImportSecrets.Providers.FakeProvider.Fetcher? = .none,
  ) throws -> ImportSecrets.Configuration {
    // Parse the full YAML configuration
    guard let data = YamlMocks.yamlContent.data(using: .utf8) else { throw TestError.dataConversionFailed }
    var configuration = try ImportSecrets.configuration(
      configurationData: data,
      sourceProviders: Self.buildProviders(
        opCLIMock: opCLIMock ?? self.opCLIMock,
        fakeProviderFetcher: fakeProviderFetcher ?? self.fakeProviderFetcher,
      ),
    )
    // Remove specified secrets from the configuration
    configuration.secrets = configuration.secrets.filter { secret in
      if let includeSecrets {
        includeSecrets.contains(secret.prefix)
      }
      else if let removeSecrets {
        !removeSecrets.contains(secret.prefix)
      }
      else {
        true
      }
    }
    return configuration
  }

  // MARK: - Full Configuration Tests

  @Test("ImportSecrets fetches secrets only from provided sources")
  func test_importSecrets_fetchesSecretsOnlyFromProvidedSources() async throws {
    // GIVEN: Full configuration from YamlMocks, excluding secrets with multiple sources and missing secret
    let configuration = try buildConfiguration(includeSecrets: [
      "TEST_MPCT_SECRET1_OP_ONLY_", "TEST_MPCT_SECRET4_FAKE_ONLY_",
    ])

    // WHEN: Getting secrets from configuration
    let result = try await ImportSecrets.getSecrets(configuration: configuration)

    // THEN: All available secrets are fetched successfully
    #expect(result["TEST_MPCT_SECRET1_OP_ONLY_ITEM1_SECRET"] == "shared-item-secret-value")
    #expect(result["TEST_MPCT_SECRET4_FAKE_ONLY_key"] == "/test/mpct/item4/secret.key")
    #expect(result.count == 2)

    #expect(opCLIMock.getItemFieldsCalls.count == 1)
    #expect(self.fakeProviderFetcher.fetchItemCalls.count == 1)
  }

  @Test("ImportSecrets fallbacks to other secret fetchers")
  func test_importSecrets_fetchesFallbacksToOtherSecretFetchers() async throws {
    // GIVEN: Full configuration from YamlMocks, excluding secrets with multiple sources and missing secret
    let configuration = try buildConfiguration(includeSecrets: ["TEST_MPCT_SECRET5_OP_MISSING_FAKE_EXISTS_"])

    // WHEN: Getting secrets from configuration
    let result = try await ImportSecrets.getSecrets(configuration: configuration)

    // THEN: All available secrets are fetched successfully
    #expect(result["TEST_MPCT_SECRET5_OP_MISSING_FAKE_EXISTS_item5_secret"] == "/test/mpct/item5/secret.item5-secret")
    #expect(result.count == 1)

    #expect(opCLIMock.getItemFieldsCalls.count == 1)
    #expect(self.fakeProviderFetcher.fetchItemCalls.count == 1)
  }

  @Test("ImportSecrets finishes the provider after fetching")
  func test_importSecrets_finishesProviderAfterFetching() async throws {
    // GIVEN: Configuration with a secret available from the fake provider
    let configuration = try buildConfiguration(includeSecrets: ["TEST_MPCT_SECRET4_FAKE_ONLY_"])

    // WHEN: Getting secrets from configuration
    _ = try await ImportSecrets.getSecrets(configuration: configuration)

    // THEN: The provider's fetcher was finished exactly once
    #expect(self.fakeProviderFetcher.finishCallsCount == 1)
  }

  @Test("ImportSecrets finishes the provider when fetching fails")
  func test_importSecrets_finishesProviderWhenFetchingFails() async throws {
    // GIVEN: Configuration whose secret is missing in every provider
    let configuration = try buildConfiguration(includeSecrets: ["TEST_MPCT_SECRET6_OP_MISSING_FAKE_MISSING_"])

    // WHEN: Getting secrets from configuration fails
    _ = try? await ImportSecrets.getSecrets(configuration: configuration)

    // THEN: The provider's fetcher was still finished
    #expect(self.fakeProviderFetcher.finishCallsCount == 1)
  }

  // MARK: - Error Scenarios Based on YamlMocks Comments

  @Test("ImportSecrets throws error when both 1Password and fake provider fail")
  func test_importSecrets_throwsErrorWhenBoth1PasswordAndFakeProviderFail() async throws {
    // GIVEN: Configuration with TEST_MPCT_SECRET6_OP_MISSING_FAKE_MISSING that fails on both providers
    let configuration = try buildConfiguration(includeSecrets: ["TEST_MPCT_SECRET6_OP_MISSING_FAKE_MISSING_"])

    // WHEN/THEN: Getting secrets throws error when both providers fail
    await #expect(
      throws: ImportSecrets.Error.failedToFetchSecrets([
        "TEST_MPCT_SECRET6_OP_MISSING_FAKE_MISSING_all keys": [
          String(
            describing: ImportSecrets.Providers.FakeProvider.Fetcher.FetchError.failedToFetch(
              keyMissing: "/test/mpct/item6/secret.missing"
            )
          )
        ],
        "TEST_MPCT_SECRET6_OP_MISSING_FAKE_MISSING_item6-secret": [
          String(describing: SecretsInterface.Error.missingSecrets(["item6-secret"]))
        ],
      ])
    ) { try await ImportSecrets.getSecrets(configuration: configuration) }
  }

  @Test("ImportSecrets throws error when no secrets configured")
  func test_importSecrets_throwsErrorWhenNoSecretsConfigured() async throws {
    // GIVEN: Configuration with all secrets removed
    let configuration = try buildConfiguration(includeSecrets: [])
    // WHEN/THEN: Getting secrets throws noSecretsToFetch error
    await #expect(throws: ImportSecrets.Error.self) { try await ImportSecrets.getSecrets(configuration: configuration) }
  }

  @Test("ImportSecrets throws error for unsupported provider")
  func test_importSecrets_throwsErrorForUnsupportedProvider() async throws {
    // GIVEN: YAML configuration with unsupported provider
    let yamlConfig = """
      version: 1
      sourceConfigurations:
        unsupported-provider:
          url: https://example.com
      secrets:
        - prefix: TEST_SECRET_
          sources:
            unsupported-provider:
              path: /test/path
              keys:
                - key
      """
    // WHEN/THEN: Getting secrets throws unsupportedSecretSource error
    let data = yamlConfig.data(using: .utf8)!
    await #expect(throws: ImportSecrets.Error.noSecretsToFetch) {
      try await ImportSecrets.getSecrets(
        configurationData: data,
        sourceProviders: Self.buildProviders(opCLIMock: opCLIMock, fakeProviderFetcher: fakeProviderFetcher),
      )
    }
  }
}
