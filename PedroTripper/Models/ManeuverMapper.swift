import Foundation

/// Traduz o texto da instrução do MapKit (pt-BR ou inglês) para o código
/// de ícone do Tripper Pod. O MKRoute.Step não expõe o tipo da manobra,
/// então inferimos pelas palavras da instrução, com fallback seguro
/// (siga reto) quando nada é reconhecido.
enum ManeuverMapper {

    static func icon(forInstruction instruction: String) -> UInt8 {
        let text = instruction
            .folding(options: [.diacriticInsensitive, .caseInsensitive],
                     locale: Locale(identifier: "pt_BR"))
            .lowercased()

        func has(_ words: [String]) -> Bool {
            words.contains { text.contains($0) }
        }

        // Destino
        if has(["destino", "destination", "chegou", "arrive", "voce chegou"]) {
            return TripperIcon.destination
        }

        // Rotatória (com número da saída, se houver)
        if has(["rotatoria", "roundabout", "rotunda", "balao"]) {
            return TripperIcon.roundabout(exit: roundaboutExit(in: text) ?? 1)
        }

        // Retorno
        if has(["retorno", "u-turn", "uturn", "meia-volta", "meia volta"]) {
            return TripperIcon.uTurn
        }

        let left = has(["esquerda", "left"])
        let right = has(["direita", "right"])

        // Saídas de rodovia / rampas
        if has(["saida", "exit", "rampa", "ramp"]) {
            if left { return TripperIcon.exitLeft }
            if right { return TripperIcon.exitRight }
        }

        // Bifurcação
        if has(["bifurcacao", "fork"]) {
            if left { return TripperIcon.forkLeft }
            if right { return TripperIcon.forkRight }
        }

        // Incorporar / entrar na via
        if has(["incorpore", "merge", "entre na", "acesse"]) {
            if left { return TripperIcon.mergeLeft }
            if right { return TripperIcon.mergeRight }
            return TripperIcon.straight
        }

        // Manter-se
        if has(["mantenha", "keep", "permaneca", "permanece"]) {
            if left { return TripperIcon.keepLeftSoft }
            if right { return TripperIcon.keepRightSoft }
            return TripperIcon.straight
        }

        // Viradas acentuadas / fechadas
        if has(["fechada", "acentuada", "sharp"]) {
            if left { return TripperIcon.sharpLeft }
            if right { return TripperIcon.sharpRight }
        }

        // Viradas suaves / leves
        if has(["suave", "leve", "slight", "levemente"]) {
            if left { return TripperIcon.slightLeft }
            if right { return TripperIcon.slightRight }
        }

        // Viradas comuns
        if has(["vire", "turn", "virar", "dobre"]) {
            if left { return TripperIcon.turnLeft }
            if right { return TripperIcon.turnRight }
        }

        // Siga reto / continue / fallback seguro
        return TripperIcon.straight
    }

    /// Extrai o número da saída da rotatória ("segunda saída", "3ª saída"...).
    static func roundaboutExit(in text: String) -> Int? {
        let ordinals: [(String, Int)] = [
            ("primeira", 1), ("segunda", 2), ("terceira", 3), ("quarta", 4),
            ("quinta", 5), ("sexta", 6), ("setima", 7), ("oitava", 8), ("nona", 9),
            ("first", 1), ("second", 2), ("third", 3), ("fourth", 4), ("fifth", 5)
        ]
        for (word, value) in ordinals where text.contains(word) {
            return value
        }
        // "saida 3", "3a saida", "exit 3"
        let pattern = #"(?:saida|exit)\s*(\d)|(\d)\s*(?:a|ª)?\s*saida"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: text,
                                        range: NSRange(text.startIndex..., in: text)) {
            for group in 1...2 where match.range(at: group).location != NSNotFound {
                if let range = Range(match.range(at: group), in: text),
                   let value = Int(text[range]) {
                    return value
                }
            }
        }
        return nil
    }
}
