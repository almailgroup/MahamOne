import Foundation

/// Where the AI assistant's requests go and what each one asks for
/// (src/features/ai/config.ts): Maham One's AI service, a Cloudflare Worker
/// that passes them to the model with a key kept only there
/// (docs/ai-assistant.md). It checks the signed-in person's Supabase token.
public enum AIConfig {
  /// `DEFAULT_PROXY_URL`.
  public static let defaultProxyURL = "https://maham-ai-proxy.steep-band-c624.workers.dev"

  /// `AI_PROXY_URL`: another copy of the Worker when one is given (the
  /// web's `VITE_AI_PROXY_URL`), else the default, without trailing slashes.
  public static func proxyURL(_ override: String? = nil) -> String {
    let given = WebJS.trim(override ?? "")
    return withoutTrailingSlashes(given.isEmpty ? defaultProxyURL : given)
  }

  /// `MAX_TURNS`: the most messages of a conversation sent with each question (the latest ones).
  public static let maxTurns = 20

  /// `MAX_QUESTION_LENGTH`: the longest question the box takes, in characters.
  public static let maxQuestionLength = 4000

  /// `CHAT_MAX_OUTPUT_TOKENS`: the longest answer the chat asks for, in
  /// tokens (the model's thinking counts in it too). The Worker caps it again.
  public static let chatMaxOutputTokens = 2048

  /// `CHAT_THINKING_LEVEL`: how much the model thinks before it answers
  /// (generationConfig.thinkingConfig.thinkingLevel).
  public static let chatThinkingLevel = "low"

  /// The first question of a conversation in the app: the model starts writing sooner. Later ones
  /// think a little (`chatThinkingLevel`): Google asks for more than earlier answers' text with
  /// this level, and the app sends only the text.
  public static let firstThinkingLevel = "minimal"

  /// The Worker's routes (workers/ai-proxy/src/worker.js, ROUTES).
  public static let streamPath = "/v1/stream"
  public static let generatePath = "/v1/generate"
  public static let healthPath = "/health"

  /// `.replace(/\/+$/, '')`.
  static func withoutTrailingSlashes(_ text: String) -> String {
    var scalars = Array(text.unicodeScalars)
    while scalars.last == "/" { scalars.removeLast() }
    return String(String.UnicodeScalarView(scalars))
  }
}
