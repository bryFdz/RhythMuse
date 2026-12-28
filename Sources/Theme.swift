import SwiftUI

func shownName(_ value: String) -> String {
    ["Artista desconocido", "Álbum desconocido", "Sin género"].contains(value) ? tr(value) : value
}

enum Theme {
    static let background = Color.black
    static let card = Color(white: 0.11)
    static let chip = Color(white: 0.15)
    static let selected = Color(white: 0.25)
    static let dim = Color.white.opacity(0.55)

    static let accentNames = ["Blanco", "Amarillo", "Verde", "Azul", "Rosa", "Morado"]
    static let accents: [Color] = [
        Color(white: 0.9),
        Color(red: 0.96, green: 0.83, blue: 0.29),
        Color(red: 0.45, green: 0.92, blue: 0.50),
        Color(red: 0.42, green: 0.62, blue: 1.0),
        Color(red: 1.0, green: 0.45, blue: 0.62),
        Color(red: 0.70, green: 0.52, blue: 1.0)
    ]

    static func accent(_ index: Int) -> Color {
        accents[min(max(index, 0), accents.count - 1)]
    }
}

extension Font {
    static func inter(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case Font.Weight.medium: name = "Inter24pt-Medium"
        case Font.Weight.semibold: name = "Inter24pt-SemiBold"
        case Font.Weight.bold: name = "Inter24pt-Bold"
        case Font.Weight.heavy: name = "Inter24pt-ExtraBold"
        default: name = "Inter24pt-Regular"
        }
        return .custom(name, size: size)
    }
}

// Permite volver deslizando aunque la barra de navegación esté oculta.
extension UINavigationController: UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
