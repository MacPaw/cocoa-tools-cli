#if canImport(FoundationNetworking)
  public import FoundationNetworking
#else
  public import Foundation
#endif

/// Protocol for HashiCorp Vault reader functionality.
public protocol HashiCorpVaultReaderProtocol: Sendable {
  /// Initializes HashiCorp Vault reader for fetching secrets with a given `configuration`.
  ///
  /// - Parameter configuration: A HashiCorp Vault Configuration to init this reader with.
  ///
  /// - Throws: An error if initialization failed.
  mutating func initialize(configuration: HashiCorpVaultReader.Configuration?) async throws

  /// Releases resources held by this reader once fetching is done.
  ///
  /// Call it after the last ``fetchItem(_:keys:configuration:)``. A reader that owns its URL session invalidates it
  /// (letting in-flight tasks finish); ``initialize(configuration:)`` prepares a fresh session, so the reader can be
  /// reused afterwards.
  func finish()

  /// Fetch secrets from HashiCorp Vault.
  ///
  /// - Parameters:
  ///   - item: A secret item to fetch.
  ///   - keys: A list of secrets to fetch.
  ///   - configuration: The vault configuration containing authentication and connection details.
  /// - Returns: Dictionary mapping secret names to their values.
  /// - Throws: Various errors related to authentication, network, or vault operations.
  func fetchItem(
    _ item: HashiCorpVaultReader.Element.Item,
    keys: Set<String>,
    configuration: HashiCorpVaultReader.Configuration,
  ) async throws -> [String: String]
}

/// HashiCorp Vault reader for fetching secrets from Vault servers.
public struct HashiCorpVaultReader {
  /// A vault token to authorize with.
  private(set) var vaultToken: String?

  /// A configuration every URL session of this reader is created with.
  private let urlSessionConfiguration: URLSessionConfiguration

  /// An URL session used for API requests.
  ///
  /// The reader owns it and invalidates it in ``finish()``.
  private(set) var urlSession: URLSession

  /// Initialize a new HashiCorp Vault reader.
  ///
  /// - Parameters:
  ///   - vaultToken: A vault token to authorize with.
  ///   - urlSessionConfiguration: A configuration to create the URL session with, which is used to fetch secrets from
  ///     Vault. The reader owns that session: it creates a fresh one in ``initialize(configuration:)`` and
  ///     invalidates it in ``finish()``.
  public init(vaultToken: String? = .none, urlSessionConfiguration: URLSessionConfiguration = .vault) {
    self.vaultToken = vaultToken
    self.urlSessionConfiguration = urlSessionConfiguration
    self.urlSession = URLSession(configuration: urlSessionConfiguration)
  }
}

extension HashiCorpVaultReader: Sendable {}

extension HashiCorpVaultReader: HashiCorpVaultReaderProtocol {
  /// Initializes HashiCorp Vault reader for fetching secrets with a given `configuration`.
  ///
  /// - Parameter configuration: A HashiCorp Vault Configuration to init this reader with.
  ///
  /// - Throws: An error if initialization failed.
  mutating public func initialize(configuration: Configuration?) async throws {
    guard let configuration else { throw Error.noConfigsForItem }
    // Start every run with a fresh session: the previous one was invalidated by `finish()`, or was never used.
    // Invalidating it again is harmless, and it keeps a session from being released without invalidation.
    urlSession.finishTasksAndInvalidate()
    urlSession = URLSession(configuration: urlSessionConfiguration)
    self.vaultToken = try await authenticate(configuration: configuration)
  }

  /// Invalidates the URL session, letting in-flight tasks finish.
  public func finish() { urlSession.finishTasksAndInvalidate() }

  /// Fetches a single source item.
  /// - Parameters:
  ///   - item: A unique source item.
  ///   - keys: A set of keys to fetch. If set is empty it will fetch all keys from a given `item`.
  ///   - configuration: A source configuration to use when fetching secrets.
  ///
  /// - Note: There is no need to filter fetched secrets by passed keys in the implementation.
  ///
  /// - Returns: A map where secret name is a key, and secret value is a value.
  /// - Throws: If error occurred during item fetch.
  public func fetchItem(_ item: Element.Item, keys: Set<String>, configuration: Configuration) async throws -> [String:
    String]
  {
    guard let vaultToken else {
      preconditionFailure("Vault token has not been initialized. Call initialize(configuration:) first.")
    }

    let baseRequest: URLRequest = try configuration.buildURLRequest(vaultToken: vaultToken)

    let keyValueAPI = HashiCorpVaultReader.Engine.KeyValue.API()
    let awsAPI = HashiCorpVaultReader.Engine.AWS.API()

    let fetchedSecrets =
      switch item {
      case .keyValue(let keyValue):
        try await self.fetch(
          urlRequest: keyValueAPI.adaptURLRequest(urlRequest: baseRequest, for: keyValue),
          api: keyValueAPI,
          item: keyValue,
        )
      case .aws(let aws):
        try await self.fetch(
          urlRequest: awsAPI.adaptURLRequest(urlRequest: baseRequest, for: aws),
          api: awsAPI,
          item: aws,
        )
      }

    return fetchedSecrets
  }
}
