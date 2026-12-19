import Foundation

/// What the companion says when something goes wrong, in two sizes: a plain
/// line that fits the 40-character overlay label, and the full reason for the
/// answer card. Pure, so every message is testable without a window.
public struct CompanionNotice: Equatable, Sendable {
    /// The overlay label's limit, in characters.
    public static let limit = 40

    /// At most `limit` characters, plain words, never cut mid-word.
    public let short: String
    /// Everything we know, for the answer card.
    public let full: String

    public init(short: String, full: String) {
        self.short = Self.fit(short)
        self.full = full
    }

    /// `text` on one line within `limit` characters: whole words, then "…".
    public static func fit(_ text: String, limit: Int = limit) -> String {
        let one = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard one.count > limit else { return one }
        var out = ""
        for word in one.split(separator: " ") {
            let next = out.isEmpty ? String(word) : out + " " + word
            if next.count > limit - 1 { break }
            out = next
        }
        if out.isEmpty { out = String(one.prefix(limit - 1)) }  // one long word
        while let last = out.last, ",;:-".contains(last) { out.removeLast() }
        return out + "…"
    }

    // MARK: - Errors from the brain (`error` events)

    /// A plain line for an `error` event. Short messages pass as they are;
    /// long ones get a plain summary by code, and the card keeps the message.
    public static func error(code: String, message: String) -> CompanionNotice {
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if msg.count <= limit, !msg.isEmpty { return CompanionNotice(short: msg, full: withNextStep(msg, code: code)) }
        let lower = msg.lowercased()
        let short: String
        switch code {
        case "timeout":
            short = "Tardó demasiado, así que he parado"
        case "stuck":
            short = "Atascado en el mismo paso, así que he parado"
        case "max_turns":
            short = "Se quedó sin pasos antes de terminar"
        case "unverified":
            short = "Hecho, pero no he podido comprobarlo"
        case "instant":
            short = "Esa orden no se ejecutó"
        case "insert":
            short = "No se pudo insertar"
        case "agent_acting":
            short = "Otro agente está actuando"
        case "acting_lock":
            short = "No se puede crear el bloqueo de acción"
        case "audio", "audio_busy", "audio_empty":
            short = "No te he entendido"
        case "capture_start":
            short = "Captura de pantalla parada"
        default:
            short = modelProblem(lower)?.short ?? "Eso no ha funcionado"
        }
        return CompanionNotice(short: short, full: withNextStep(msg.isEmpty ? short : msg, code: code))
    }

    /// The next step for each model failure, in the words the brain uses
    /// (providers/base.py `next_step`).
    static let keyStep = "Vuelve a escribir la clave en Ajustes > Modelos."
    static let quotaStep = "Espera un minuto o elige otro modelo."
    static let slowStep = "Vuelve a intentarlo o elige un modelo más rápido."
    static let networkStep = "Revisa tu conexión o proxy y vuelve a intentarlo."

    static func modelProblem(_ lower: String) -> (short: String, step: String)? {
        if lower.contains("401") || lower.contains("403") || lower.contains("api key") || lower.contains("unauthorized") {
            return ("El modelo rechazó la clave", keyStep)
        } else if lower.contains("429") || lower.contains("quota") || lower.contains("rate limit") {
            return ("El modelo está ocupado o sin cuota", quotaStep)
        } else if lower.contains("timed out") || lower.contains("took longer") || lower.contains("timeout") {
            return ("El modelo tardó demasiado", slowStep)
        } else if lower.contains("connect") || lower.contains("network") || lower.contains("offline") {
            return ("No se pudo conectar con el modelo", networkStep)
        }
        return nil
    }

    /// The card says what to do next for a model failure, unless the brain
    /// already did (it leads its message with the step).
    static func withNextStep(_ full: String, code: String) -> String {
        let named = ["timeout", "stuck", "max_turns", "unverified", "instant", "insert", "agent_acting", "acting_lock",
                     "audio", "audio_busy", "audio_empty", "capture_start"]
        guard !named.contains(code), let step = modelProblem(full.lowercased())?.step else { return full }
        let known = [keyStep, quotaStep, slowStep, networkStep, "Vuelve a escribir la clave", "Espera un minuto",
                     "Vuelve a intentarlo en un minuto", "Revisa tu conexión"]
        if known.contains(where: { full.contains($0) }) { return full }
        return full + (full.hasSuffix(".") ? " " : ". ") + step
    }

    // MARK: - The connection to the brain

    /// Lost the connection; Freefall is trying again by itself.
    public static func reconnecting(reason: String, attempt: Int, of total: Int) -> CompanionNotice {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return CompanionNotice(
            short: "Se perdió el cerebro. Reconectando",
            full: "Freefall perdió la conexión con el cerebro" + (why.isEmpty ? "" : " (\(why))")
                + ". It is reconnecting by itself (try \(attempt) of \(total)). Nothing runs until it is back.")
    }

    /// Back after a lost connection.
    public static let reconnected = CompanionNotice(
        short: "Conectado de nuevo",
        full: "Freefall está conectado de nuevo al cerebro. La tarea que estaba en marcha cuando se cortó la conexión se paró; pídela otra vez.")

    /// Every try failed: the user decides what next.
    public static func gaveUp(reason: String, tries: Int) -> CompanionNotice {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return CompanionNotice(
            short: "No se puede conectar con el cerebro",
            full: "Freefall no pudo conectar con el cerebro tras \(tries) intentos" + (why.isEmpty ? "" : " (\(why))")
                + ". Check Settings > Brain, or ask again to try once more.")
    }

    // MARK: - Live

    /// Live was refused because the voice stays on this Mac. Names what keeps
    /// Live off: the speech `model` picked, the "Voice stays on this Mac"
    /// switch (`whisperServer`), or, with neither set in the app, the
    /// connected brain's own choice. Both settings are named when both are
    /// on: changing only one would leave Live refused. What to do comes
    /// first, because the bubble cuts long text. For a setting it never says
    /// the voice stays here: a brain someone else started can ignore it.
    public static func liveRefused(model: LocalSpeechModel?, whisperServer: Bool) -> CompanionNotice {
        let why = " Live streams your voice to its model."
        if let model {
            return CompanionNotice(
                short: "\(model.name) is picked: Live is off",
                full: (whisperServer
                    ? "Para usar el modo en vivo, en Ajustes > Voz elige Nube en Reconocimiento de voz y desactiva La voz se queda en este Mac."
                    : "Para usar el modo en vivo, elige Nube en lugar de \(model.name) en Ajustes > Voz > Reconocimiento de voz.") + why)
        }
        if whisperServer {
            return CompanionNotice(
                short: "La voz se queda en este Mac: el modo en vivo está desactivado",
                full: "Para usar el modo en vivo, desactiva La voz se queda en este Mac en Ajustes > Voz." + why)
        }
        return CompanionNotice(
            short: "El cerebro mantiene la voz en local: el modo en vivo está desactivado",
            full: "To use Live, start the brain with a cloud --stt, or set stt in ~/.config/freefall/config.toml. "
                + "Si acabas de cambiar Ajustes > Voz, vuelve a intentarlo en un momento.")
    }
}

/// When to try the brain again after the connection drops: a few quick tries
/// that back off, then stop and say so. Pure, so the schedule is testable.
public struct ReconnectPolicy: Equatable, Sendable {
    public let delays: [Double]

    public init(delays: [Double] = [0.5, 1, 2, 4, 8]) { self.delays = delays }

    public var tries: Int { delays.count }

    /// Seconds before try `attempt` (1-based), or nil when every try is used.
    public func delay(before attempt: Int) -> Double? {
        attempt >= 1 && attempt <= delays.count ? delays[attempt - 1] : nil
    }
}
