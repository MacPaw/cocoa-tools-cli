#if canImport(FoundationNetworking)
  public import FoundationNetworking
#else
  public import Foundation
#endif

extension URLSessionConfiguration {
  /// The default URL session configuration for `TestsOTELReporter` exports.
  public static var otlpExport: URLSessionConfiguration {
    let configuration: URLSessionConfiguration = .ephemeral

    #if os(Linux)
      // Do not keep connections alive. On Linux, a session that still holds TLS connections in libcurl's cache when
      // it is torn down aborts the process: "_MultiHandle deallocated with non-zero retain count".
      configuration.httpAdditionalHeaders = ["Connection": "close"]
    #endif

    return configuration
  }
}
