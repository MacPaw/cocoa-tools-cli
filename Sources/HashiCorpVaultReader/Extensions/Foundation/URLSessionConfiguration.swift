#if canImport(FoundationNetworking)
  public import FoundationNetworking
#else
  public import Foundation
#endif

extension URLSessionConfiguration {
  /// A default URL session configuration for `HashiCorpVaultReader`.
  public static var vault: URLSessionConfiguration {
    let configuration: URLSessionConfiguration = .ephemeral

    configuration.httpMaximumConnectionsPerHost = 10

    return configuration
  }
}
