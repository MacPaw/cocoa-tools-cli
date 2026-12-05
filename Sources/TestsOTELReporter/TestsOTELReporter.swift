public import CI
public import Foundation
import SharedLogger

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

/// Exports metrics about a completed test run to an OpenTelemetry collector.
///
/// The reporter derives test metrics — test case counts by result status, a histogram of test
/// case durations, summed suite durations and the total run duration — plus per-target line
/// coverage, and pushes them to an OTLP/HTTP endpoint as JSON. Individual test cases are sent as
/// log records, so that their names never become metric series.
public struct TestsOTELReporter {
  /// Configuration for this push.
  public let configuration: Configuration

  /// The CI the run executed on, used to derive resource attributes.
  private let ci: any CIInterface
  /// Configuration of the URL session that each export creates.
  private let urlSessionConfiguration: URLSessionConfiguration

  /// Initializes a reporter.
  ///
  /// - Parameters:
  ///   - configuration: Configuration for this push.
  ///   - ci: The CI the run executed on. Defaults to the detected current CI.
  ///   - urlSessionConfiguration: Configuration of the URL session an export creates for its requests. The session
  ///     lives for the rest of the process.
  public init(
    configuration: Configuration,
    ci: any CIInterface = CI.current,
    urlSessionConfiguration: URLSessionConfiguration = .ephemeral,
  ) {
    self.configuration = configuration
    self.ci = ci
    self.urlSessionConfiguration = urlSessionConfiguration
  }

  /// Builds the OTLP payload for a test run without sending it.
  ///
  /// - Parameter testRun: The completed test run.
  /// - Returns: The JSON-encoded OTLP `ExportMetricsServiceRequest`.
  /// - Throws: An encoding error if the payload cannot be serialized.
  public func payload(for testRun: TestRun) throws -> Data {
    try payload(testRun: testRun, lineCoverage: .none)
  }

  /// Builds the OTLP payload for a test run and its line coverage without sending it.
  ///
  /// - Parameters:
  ///   - testRun: The completed test run, if there is one to report.
  ///   - lineCoverage: Line coverage of the run, if there is any to report.
  /// - Returns: The JSON-encoded OTLP `ExportMetricsServiceRequest`.
  /// - Throws: An encoding error if the payload cannot be serialized.
  public func payload(testRun: TestRun?, lineCoverage: LineCoverage?) throws -> Data {
    let request = OTLPMetricsBuilder(
      isPerSuiteEnabled: configuration.isPerSuiteEnabled,
      serviceName: configuration.serviceName,
      timestamp: configuration.timestamp,
    )
    .build(
      testRun: testRun,
      lineCoverage: lineCoverage,
      repository: ci.repository,
      cicd: ci.cicd,
      ciProviderName: ci.type.name,
    )

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

    return try encoder.encode(request)
  }

  /// Builds the OTLP logs payloads for a test run without sending them.
  ///
  /// - Parameter testRun: The completed test run.
  /// - Returns: The JSON-encoded OTLP `ExportLogsServiceRequest`s, one per batch of test cases, or
  ///   none when the run has no test cases.
  /// - Throws: An encoding error if a payload cannot be serialized.
  public func logPayloads(for testRun: TestRun) throws -> [Data] {
    let requests = OTLPLogsBuilder(serviceName: configuration.serviceName, timestamp: configuration.timestamp)
      .build(
        testRun: testRun,
        repository: ci.repository,
        cicd: ci.cicd,
        ciProviderName: ci.type.name,
      )

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

    return try requests.map { try encoder.encode($0) }
  }

  /// Exports the metrics for a test run.
  ///
  /// When the configuration requests a dry run, the payload is built and returned without any
  /// network request being made.
  ///
  /// - Parameter testRun: The completed test run.
  /// - Returns: The JSON-encoded payload that was sent, or would have been sent.
  /// - Throws: ``Error`` if the collector rejects the export, or a `URLSession` error.
  @discardableResult
  public func report(_ testRun: TestRun) async throws -> Data {
    try await report(testRun: testRun, lineCoverage: .none)
  }

  /// Exports the metrics for a test run and its line coverage, then its per-test-case logs.
  ///
  /// Metrics are sent first, so a failing logs export cannot keep them from being delivered.
  /// When the configuration requests a dry run, the payloads are built and returned without any
  /// network request being made; use ``logPayloads(for:)`` for the logs.
  ///
  /// - Parameters:
  ///   - testRun: The completed test run, if there is one to report.
  ///   - lineCoverage: Line coverage of the run, if there is any to report.
  /// - Returns: The JSON-encoded metrics payload that was sent, or would have been sent.
  /// - Throws: ``Error`` if the collector rejects an export, or a `URLSession` error.
  @discardableResult
  public func report(testRun: TestRun?, lineCoverage: LineCoverage?) async throws -> Data {
    logCIContext()
    let payload = try payload(testRun: testRun, lineCoverage: lineCoverage)

    guard !configuration.isDryRun else {
      log.debug("Dry run: skipping OTLP export of \(payload.count) bytes")
      return payload
    }

    // One session serves the metrics and every logs batch. It is kept alive on purpose: on Linux,
    // swift-corelibs-foundation has aborted ("`_MultiHandle` deallocated with non-zero retain count") after a session
    // was invalidated and released, and releasing a session that opened connections is the suspected cause. That is
    // unconfirmed, and this path has not been tried without the leak. The reporter is destroyed when the command's
    // `run()` returns, so storing the session in it would not keep it alive either.
    let urlSession = URLSession(configuration: urlSessionConfiguration)
    _ = Unmanaged.passRetained(urlSession)

    try await send(
      payload,
      kind: "metrics",
      to: configuration.metricsURL,
      headers: configuration.headers,
      using: urlSession,
    )

    if let testRun {
      let logPayloads = try logPayloads(for: testRun)
      for (index, logPayload) in logPayloads.enumerated() {
        try await send(
          logPayload,
          kind: "logs (batch \(index + 1)/\(logPayloads.count))",
          to: configuration.logsURL,
          headers: configuration.logsHeaders,
          using: urlSession,
        )
      }
    }

    return payload
  }

  /// POSTs a JSON payload to a collector.
  ///
  /// - Parameters:
  ///   - body: The JSON-encoded payload.
  ///   - kind: What is being sent, for the log line, such as `metrics`.
  ///   - url: The URL to send it to.
  ///   - headers: Headers sent with the request.
  ///   - urlSession: The session to send the request with.
  /// - Throws: ``Error`` if the collector rejects the payload, or a `URLSession` error.
  private func send(
    _ body: Data,
    kind: String,
    to url: URL,
    headers: [String: String],
    using urlSession: URLSession,
  ) async throws {
    let safeURL = Error.redacted(url)
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    request.httpBody = body

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await urlSession.data(for: request)
    }
    catch {
      // `URLError` descriptions embed the unredacted URL, so log only its code and localized text.
      let reason =
        (error as? URLError).map { "\($0.localizedDescription) (code \($0.code.rawValue))" } ?? "\(type(of: error))"
      log.error("Exporting \(kind) to \(safeURL) failed: \(reason)")
      throw error
    }

    guard let httpResponse = response as? HTTPURLResponse else {
      throw Error.responseNotHTTP(response, url: safeURL)
    }
    guard (200..<300).contains(httpResponse.statusCode) else {
      throw Error.wrongStatusCode(httpResponse.statusCode, url: safeURL, body: String(data: data, encoding: .utf8))
    }
    log.info("Exported \(kind) to \(safeURL): HTTP \(httpResponse.statusCode), \(body.count) bytes")
  }
}

extension TestsOTELReporter {
  /// Logs the CI metadata that is attached to the export: shared values as resource attributes,
  /// run-unique ones on each log record.
  ///
  /// Attributes the CI cannot report are omitted from the payload, so they are logged as a
  /// warning: the matching dashboard variables stay empty.
  private func logCIContext() {
    let repository = ci.repository
    let run = ci.cicd.run
    let values: [(name: String, value: String?)] = [
      (SemanticConventions.Resource.cicdProviderName, ci.type.name),
      (SemanticConventions.Resource.vcsProviderName, repository.provider),
      (SemanticConventions.Resource.vcsOwnerName, repository.organizationName),
      (SemanticConventions.Resource.vcsRepositoryName, repository.repositoryName),
      (SemanticConventions.Resource.cicdPipelineName, ci.cicd.pipelineName),
      (SemanticConventions.Resource.cicdPipelineStageName, run.stageName),
      (SemanticConventions.Resource.cicdPipelineTaskName, run.taskName),
      (SemanticConventions.Resource.cicdPipelineRunID, run.id),
      (SemanticConventions.Resource.cicdPipelineRunNumber, run.number),
      (SemanticConventions.Resource.cicdPipelineRunURL, run.url?.absoluteString),
    ]

    log.info("CI context attached to the export:")
    for (name, value) in values {
      if let value {
        log.info("  \(name) = \(value)")
      }
      else {
        log.warning("  \(name) is not reported by \(ci.type.name); omitted from the export")
      }
    }
  }
}

extension TestsOTELReporter: Sendable {}
