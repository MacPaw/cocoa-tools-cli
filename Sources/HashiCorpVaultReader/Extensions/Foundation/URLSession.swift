#if canImport(FoundationNetworking)
  public import FoundationNetworking
#else
  public import Foundation
#endif

extension URLSession {
  /// A default session for `HashiCorpVaultReader`.
  ///
  /// It is created once and lives for the whole process. A session built per reader and released without
  /// `invalidateAndCancel()` makes swift-corelibs-foundation on Linux deallocate its libcurl `_MultiHandle`
  /// with a non-zero retain count.
  public static let vault: URLSession = .init(configuration: .vault)
}
