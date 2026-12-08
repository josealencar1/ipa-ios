import UIKit
import CoreText

struct FontChoice: Identifiable, Hashable {
    let name: String
    let label: String
    var id: String { name }
}

enum FontCatalog {
    static let defaultName = "system-heavy"

    static let choices: [FontChoice] = [
        FontChoice(name: "system-heavy", label: "Sistema Pesada"),
        FontChoice(name: "system-black", label: "Sistema Black"),
        FontChoice(name: "system-rounded", label: "Sistema Arredondada"),
        FontChoice(name: "HelveticaNeue-CondensedBlack", label: "Helvetica Cond. Black"),
        FontChoice(name: "Helvetica-Bold", label: "Helvetica Bold"),
        FontChoice(name: "AvenirNext-Heavy", label: "Avenir Next Heavy"),
        FontChoice(name: "Futura-CondensedExtraBold", label: "Futura Condensada"),
        FontChoice(name: "GillSans-Bold", label: "Gill Sans Bold"),
        FontChoice(name: "Rockwell-Bold", label: "Rockwell Bold"),
        FontChoice(name: "Georgia-Bold", label: "Georgia Bold"),
        FontChoice(name: "Didot-Bold", label: "Didot Bold"),
        FontChoice(name: "Baskerville-Bold", label: "Baskerville Bold"),
        FontChoice(name: "Copperplate-Bold", label: "Copperplate"),
        FontChoice(name: "AmericanTypewriter-Bold", label: "Máquina de escrever"),
        FontChoice(name: "Courier-Bold", label: "Courier Bold"),
        FontChoice(name: "Menlo-Bold", label: "Menlo Bold"),
        FontChoice(name: "MarkerFelt-Wide", label: "Marker Felt"),
        FontChoice(name: "ChalkboardSE-Bold", label: "Chalkboard"),
        FontChoice(name: "SnellRoundhand-Black", label: "Cursiva Snell"),
        FontChoice(name: "Zapfino", label: "Zapfino"),
    ]

    static func label(for name: String) -> String {
        choices.first { $0.name == name }?.label ?? name
    }

    static func font(named name: String, size: CGFloat) -> CTFont {
        switch name {
        case "system-heavy":
            return toCTFont(UIFont.systemFont(ofSize: size, weight: .heavy))
        case "system-black":
            return toCTFont(UIFont.systemFont(ofSize: size, weight: .black))
        case "system-rounded":
            let base = UIFont.systemFont(ofSize: size, weight: .heavy)
            if let desc = base.fontDescriptor.withDesign(.rounded) {
                return toCTFont(UIFont(descriptor: desc, size: size))
            }
            return toCTFont(base)
        default:
            return CTFontCreateWithName(name as CFString, size, nil)
        }
    }

    /// UIFont e CTFont são "toll-free bridged".
    private static func toCTFont(_ font: UIFont) -> CTFont {
        unsafeBitCast(font, to: CTFont.self)
    }
}
