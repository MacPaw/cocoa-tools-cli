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
    #if os(Linux)
      // Do not keep connections alive. On Linux, a session that still holds TLS connections in libcurl's cache when
      // it is torn down aborts the process: "_MultiHandle deallocated with non-zero retain count".
      configuration.httpAdditionalHeaders = ["Connection": "close"]
    #endif

    return configuration
  }
}
