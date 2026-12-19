import FreefallClient
import FreefallCore
import SwiftUI

/// Step 3, Voice: the talk shortcut, then speech to text. The on-device
/// models are the installer from Settings > Voice (`SpeechModels`): size,
/// installed state, the recommended default, download progress and Cancel.
/// Nothing downloads until the user picks a model, and nothing is bundled in
/// the DMG; every file is checked against its SHA-256 by the brain before it
/// counts. Continuing with no model is fine: speech then goes to the cloud,
/// or the user types instead.
extension OnboardingView {
    @ViewBuilder var voiceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Mantén").font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
                if state.companion.talk == .defaultTalk {
                    OBKeycap(text: "⌃ control")
                    Text("+").font(.title3).foregroundStyle(OB.ink2)
                    OBKeycap(text: "space")
                } else {
                    OBKeycap(text: state.companion.talk.display)
                }
                Text("to talk, in any app.").font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
            }
            .accessibilityElement(children: .ignore)
            .obLabel("Mantén \(state.companion.talk.words) para hablar, en cualquier app. Cámbialo en Ajustes > Atajos.")

            speechModelList

            OBSwitch(title: "Leer también las respuestas en voz alta", detail: "Desactivado por defecto. Las respuestas siempre aparecen escritas; esto además las lee en voz alta.",
                     isOn: $state.voiceOn, hint: "Activa o desactiva las respuestas habladas. Las respuestas siguen escritas en pantalla.")
            if state.voiceOn {
                HStack(spacing: 12) {
                    OBSegments(label: "Voz de las respuestas", options: [(SpeechSettings.Engine.system, "En este Mac"), (.openai, "OpenAI")],
                               selection: Binding(get: { state.voiceEngine }, set: { e in
                                   state.voiceEngine = e
                                   state.voiceName = ""
                               }))
                    Button { state.playTestReply() } label: {
                        Label("Reproducir una respuesta de prueba", systemImage: "speaker.wave.2.fill").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Reproducir una respuesta de prueba", hint: "Dice una frase de ejemplo con la voz elegida. No necesita micrófono.")
                }
                Text(voiceNote).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { if !isStatic { speech.refresh() } }
    }

    var voiceNote: String {
        if state.voiceEngine == .system { return "Spoken on this Mac. Nothing leaves it." }
        return state.keyIsSaved("OPENAI_API_KEY")
            ? "El texto de cada respuesta va a OpenAI." : "Necesita una clave de OpenAI. Hasta entonces habla con la voz del Mac."
    }

    // MARK: Speech to text

    @ViewBuilder var speechModelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Voz a texto").font(.system(.headline)).foregroundStyle(OB.ink)
                .obLabel("Voz a texto").accessibilityAddTraits(.isHeader)
            if !speech.available {
                Text("La voz en el Mac necesita Python 3.12 o 3.13 en este cerebro. Puedes seguir usando la nube o configurarla más tarde en Ajustes > Voz.")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            } else if speech.needsRuntime {
                Text("La voz en el Mac no forma parte de este cerebro. Freefall.dmg la incluye. Puedes seguir usando la nube.")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(LocalSpeechModel.all.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Rectangle().fill(OB.line).frame(height: 1).padding(.leading, 14) }
                    speechRow(m)
                }
                Rectangle().fill(OB.line).frame(height: 1).padding(.leading, 14)
                cloudRow
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(OB.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(OB.line, lineWidth: 1))
            Text(speechNote).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    var speechNote: String {
        state.speechModel.isEmpty
            ? "No se descarga nada hasta que eliges un modelo. Puedes continuar sin ninguno y elegirlo más tarde en Ajustes > Voz."
            : "Tu voz se queda en este Mac, así que el modo en vivo está desactivado. El texto de lo que dices sigue yendo a tu modelo."
    }

    func speechRow(_ m: LocalSpeechModel) -> some View {
        let s = speech.state(m.id)
        let inUse = state.speechModel == m.id && s == .ready
        return HStack(spacing: 12) {
            Image(systemName: inUse ? "checkmark.circle.fill" : "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(inUse ? OB.accentText : OB.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.name).font(.system(.body, weight: .semibold)).foregroundStyle(OB.ink)
                    Text(m.isDefault ? "Recomendado · \(m.size)" : m.size).font(.callout).foregroundStyle(OB.ink2)
                }
                if case .downloading(let p) = s {
                    HStack(spacing: 8) {
                        OBProgressBar(value: p).frame(width: 180)
                        Text("Descargando \(Int(p * 100))%").font(.callout.monospacedDigit()).foregroundStyle(OB.ink2)
                    }
                } else if case .failed(let why) = s {
                    Text(why).font(.callout).foregroundStyle(OB.ink).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(m.note).font(.callout).foregroundStyle(OB.ink2).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            speechAction(m, s, inUse: inUse)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder func speechAction(_ m: LocalSpeechModel, _ s: SpeechModelState, inUse: Bool) -> some View {
        switch s {
        case .checking, .unavailable:
            if speech.available && !speech.needsRuntime && !isStatic { ProgressView().controlSize(.small) }
        case .missing, .failed:
            Button(s == .missing ? "Descargar" : "Volver a intentar") { download(m) }
                .buttonStyle(OBSecondaryButton())
                .disabled(speech.working != nil || speech.needsRuntime || !speech.available)
                .obControl("Descargar \(m.name)", hint: "Descarga \(m.size) una vez desde Hugging Face, comprueba cada archivo y mantiene tu voz en este Mac")
        case .downloading:
            Button("Cancelar") { speech.cancel() }
                .buttonStyle(OBSecondaryButton())
                .obControl("Cancelar la descarga", hint: "Para la descarga de \(m.name). No se guarda nada a medio descargar.")
        case .ready:
            if inUse {
                OBStatusTag(on: true, onText: "En uso").obLabel("\(m.name): in use")
            } else {
                Button("Usar") { state.speechModel = m.id }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Usar \(m.name)", hint: "Ya está en este Mac. Convierte tu voz en texto aquí.")
            }
        }
    }

    func download(_ m: LocalSpeechModel) {
        speech.install(m.id) { [state] in state.speechModel = m.id }
    }

    var cloudRow: some View {
        let on = state.speechModel.isEmpty
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "cloud")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? OB.accentText : OB.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Nube").font(.system(.body, weight: .semibold)).foregroundStyle(OB.ink)
                Text("Sin descarga. Tu voz va con tu petición a las empresas que aceptaste.")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if on {
                OBStatusTag(on: true, onText: "En uso").obLabel("Voz a texto en la nube: en uso")
            } else {
                Button("Usar") { state.speechModel = "" }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Usar voz a texto en la nube", hint: "Envía tu voz con tu petición en lugar de dejarla en este Mac")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// A thin progress bar drawn in SwiftUI (so it also renders to PNG).
struct OBProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(OB.line)
                Capsule().fill(OB.action).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progreso de la descarga")
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}
