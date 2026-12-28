import Foundation
import Combine
import AVFoundation
import AudioToolbox

/// Voz nas manobras: anuncia a próxima instrução a ~500 m, ~200 m e
/// na hora (~30 m), sem repetir o mesmo aviso. A categoria de áudio
/// mistura com música/intercomunicador (abaixa o volume dos outros
/// por um instante em vez de cortar).
final class VoiceGuide: ObservableObject {
    private let synthesizer = AVSpeechSynthesizer()
    private var announced: Set<String> = []
    private var audioConfigured = false

    /// Limpa os avisos já dados (nova rota, rota encerrada).
    func reset() {
        announced.removeAll()
    }

    /// Chamado ~1×/s durante a navegação. `stepKey` identifica o
    /// passo atual (versão da rota + índice), para não repetir o
    /// mesmo aviso e voltar a avisar após recálculo.
    func announceManeuver(instructions: String, distanceMeters: Double,
                          stepKey: String, language: String) {
        let clean = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, distanceMeters >= 0 else { return }
        // Do mais perto para o mais longe: se o passo já nasce curto
        // (ex.: 150 m), avisa uma vez só, com a distância real.
        for threshold in [30.0, 200.0, 500.0] where distanceMeters <= threshold {
            let key = "\(stepKey)|\(Int(threshold))"
            guard !announced.contains(key) else { continue }
            // Marca também os limiares maiores: não faz sentido avisar
            // "em 500 m" depois de já ter avisado "em 200 m".
            for other in [30.0, 200.0, 500.0] where other >= threshold {
                announced.insert("\(stepKey)|\(Int(other))")
            }
            speak(maneuverText(instructions: clean,
                               distanceMeters: distanceMeters,
                               language: language),
                  language: language)
            return
        }
    }

    func announceArrival(destinationName: String, language: String) {
        let text = language == "en"
            ? "You have arrived at \(destinationName)."
            : "Você chegou ao destino: \(destinationName)."
        speak(text, language: language)
    }

    /// Aviso curto de velocidade acima do limite definido pelo Pedro:
    /// um bipe + frase curta.
    func announceSpeed(limitKmh: Int, language: String) {
        AudioServicesPlaySystemSound(1057) // bipe curto do sistema
        let text = language == "en"
            ? "Attention: above your \(limitKmh) kilometers per hour limit."
            : "Atenção: acima do seu limite de \(limitKmh) quilômetros por hora."
        speak(text, language: language)
    }

    // MARK: - Texto e fala

    private func maneuverText(instructions: String, distanceMeters: Double,
                              language: String) -> String {
        if distanceMeters <= 60 {
            return language == "en" ? "Now, \(lowercasedFirst(instructions))"
                                    : "Agora, \(lowercasedFirst(instructions))"
        }
        // Arredonda para falar números redondos (500, 200, 150…).
        let rounded = distanceMeters >= 300
            ? Int((distanceMeters / 100).rounded()) * 100
            : Int((distanceMeters / 50).rounded()) * 50
        if language == "en" {
            return "In \(rounded) meters, \(lowercasedFirst(instructions))"
        }
        return "Em \(rounded) metros, \(lowercasedFirst(instructions))"
    }

    private func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    private func speak(_ text: String, language: String) {
        configureAudioSession()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(
            language: language == "en" ? "en-US" : "pt-BR")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.volume = 1.0
        synthesizer.speak(utterance)
    }

    private func configureAudioSession() {
        guard !audioConfigured else { return }
        audioConfigured = true
        let session = AVAudioSession.sharedInstance()
        // .playback + mix/duck: a voz sai no fone/intercomunicador e
        // só abaixa a música por um instante, sem interromper.
        try? session.setCategory(.playback, mode: .voicePrompt,
                                 options: [.mixWithOthers, .duckOthers])
        try? session.setActive(true)
    }
}
