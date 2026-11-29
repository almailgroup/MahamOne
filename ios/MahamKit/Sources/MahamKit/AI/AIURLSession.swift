import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// The AI client's network on URLSession. On Apple platforms an answer is
/// read as it arrives (`bytes(for:)`), a line at a time; on Linux, where
/// URLSession has no `bytes(for:)`, it arrives whole.
public struct URLSessionAINetwork: AINetwork {
  let session: URLSession

  public init(session: URLSession = .shared) {
    self.session = session
  }

  public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    #if canImport(Darwin)
      let (data, response) = try await session.data(for: request)
    #else
      let (data, response): (Data, URLResponse) = try await withCheckedThrowingContinuation { continuation in
        session.dataTask(with: request) { data, response, error in
          if let error {
            continuation.resume(throwing: error)
          } else if let data, let response {
            continuation.resume(returning: (data, response))
          } else {
            continuation.resume(throwing: URLError(.badServerResponse))
          }
        }.resume()
      }
    #endif
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }

  public func bytes(for request: URLRequest) async throws -> (AIBody, HTTPURLResponse) {
    #if canImport(Darwin)
      let (bytes, response) = try await session.bytes(for: request)
      guard let http = response as? HTTPURLResponse else {
        bytes.task.cancel()
        throw URLError(.badServerResponse)
      }
      let task = bytes.task
      let (body, continuation) = AIBody.makeStream()
      let pump = Task {
        do {
          var line = Data()
          for try await byte in bytes {
            line.append(byte)
            // Each line as soon as it ends, so each event is read when it is complete.
            if byte == 0x0A || line.count >= 4096 {
              continuation.yield(line)
              line.removeAll(keepingCapacity: true)
            }
          }
          if !line.isEmpty { continuation.yield(line) }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in
        pump.cancel()
        task.cancel()
      }
      return (body, http)
    #else
      let (data, http) = try await data(for: request)
      let (body, continuation) = AIBody.makeStream()
      continuation.yield(data)
      continuation.finish()
      return (body, http)
    #endif
  }
}
