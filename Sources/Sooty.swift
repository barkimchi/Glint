import AppKit

// The character on the Grok Bot button is Sooty from Aora Bot (github.com/sam70361/aora-bot, MIT; the notice is
// in Resources/ThirdPartyNotices.txt). The outline, the moods and their measurements are Aora Bot's, in its own
// units, so they can be checked against it. The drawing and motion are Glint's.

enum SootyColor: String, CaseIterable, Identifiable {
    case cream, black, amber, sky

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var body: NSColor {
        switch self {
        case .cream: return .sooty(0xF1E2C1)
        case .black: return .sooty(0x1F1F1F)
        case .amber: return .sooty(0xFFB21A)
        case .sky: return .sooty(0xA9D6EA)
        }
    }

    /// The dots and strokes beside it are thin, so they get a tone that reads on both white and near-black.
    var marks: NSColor {
        switch self {
        case .cream: return .sooty(0xC9AE73)
        case .black: return .sooty(0x8C8C8C)
        case .amber: return .sooty(0xF0A000)
        case .sky: return .sooty(0x6FAFD0)
        }
    }

    var face: NSColor { self == .black ? .white : .sooty(0x2B2420) }

    /// The button floats over anything, so the edge has to hold on both light and dark: black gets a light rim.
    var rim: NSColor { self == .black ? NSColor(white: 1, alpha: 0.6) : NSColor(white: 0, alpha: 0.12) }
}

private extension NSColor {
    static func sooty(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

enum SootyMood: String, CaseIterable {
    case calm, curious, thinking, surprised
    /// Made for Glint from the same parts.
    case pleased, clench, peek

    /// Nothing is going on, so it's free to do things by itself.
    var isIdle: Bool { self == .calm || self == .curious }

    /// The pointer is this close to the middle when Sooty gets curious, and this far when that ends.
    static let near: CGFloat = 62, far: CGFloat = 76

    /// Pressed beats thinking, thinking beats a pointer passing by. `parked` is how far the pointer is while the
    /// button rests beside it: both limits stay inside that, so it rests calm even at the closest distance.
    static func resolve(pressed: Bool, thinking: Bool, distance: CGFloat, was: SootyMood, parked: CGFloat = .infinity) -> SootyMood {
        if pressed { return .surprised }
        if thinking { return .thinking }
        return distance < (was == .curious ? min(far, parked - 6) : min(near, parked - 20)) ? .curious : .calm
    }

    var face: SootyFace {
        switch self {
        case .calm: return SootyFace()
        case .curious: return SootyFace(eye: 49, gap: 46.8, mouthW: 10.6, mouthH: 11, tilt: 4)
        case .thinking: return SootyFace(eyeX: 13.4, eyeY: 21.5, mouthW: 37.2, mouthH: 11.2, tilt: -9, follow: 0.3, dots: 1)
        case .surprised: return SootyFace(eye: 51.3, gap: 49.1, eyeY: 6, mouthW: 24.5, mouthH: 29.6, mouthY: -43.1, strokes: 1)
        case .pleased: return SootyFace(eyeY: 2, follow: 0.4, eyes: .smile)
        case .clench: return SootyFace(eyeY: 2, follow: 0, eyes: .clench, sag: 0.05)
        case .peek: return SootyFace(gap: 45, eyeY: -3.5, tilt: -4, eyes: .slit, sag: 0.04)
        }
    }
}

/// One expression, in Aora Bot's units with y up, measured from the middle of the body.
struct SootyFace: Equatable {
    var eye: CGFloat = 34.6
    /// From the middle of the face to the middle of an eye.
    var gap: CGFloat = 44.6
    var eyeX: CGFloat = 0
    var eyeY: CGFloat = 6.5
    var mouthW: CGFloat = 0
    var mouthH: CGFloat = 0
    var mouthY: CGFloat = -38.2
    /// Degrees, clockwise.
    var tilt: CGFloat = 0
    /// How much of the look toward the pointer the eyes take.
    var follow: CGFloat = 1
    var dots: CGFloat = 0
    var strokes: CGFloat = 0
    var eyes = SootyEyes.open
    /// How far the body sinks.
    var sag: CGFloat = 0
    /// 1 with both eyes closed, on the way from one kind of eye to another.
    var shut: CGFloat = 0

    func mixed(with b: SootyFace, _ t: CGFloat) -> SootyFace {
        func mix(_ k: KeyPath<SootyFace, CGFloat>) -> CGFloat { self[keyPath: k] + (b[keyPath: k] - self[keyPath: k]) * t }
        return SootyFace(eye: mix(\.eye), gap: mix(\.gap), eyeX: mix(\.eyeX), eyeY: mix(\.eyeY), mouthW: mix(\.mouthW),
                         mouthH: mix(\.mouthH), mouthY: mix(\.mouthY), tilt: mix(\.tilt), follow: mix(\.follow),
                         dots: mix(\.dots), strokes: mix(\.strokes), eyes: t < 0.5 ? eyes : b.eyes, sag: mix(\.sag),
                         shut: eyes == b.eyes ? mix(\.shut) : max(mix(\.shut), 1 - abs(2 * t - 1)))
    }
}

/// What an eye is drawn as. All but the open one are drawn here as the left eye, in Aora Bot's units with y up, around
/// the middle of what they take up.
enum SootyEyes {
    case open, smile, slit, clench

    private static let line: CGFloat = 10.5

    /// How much room it takes, line included. An open eye is as big as the face says.
    func size(_ eye: CGFloat) -> CGSize {
        switch self {
        case .open: return CGSize(width: eye, height: eye)
        case .smile: return CGSize(width: 44.5, height: 28.5)
        case .slit: return CGSize(width: 40, height: 15.9)
        case .clench: return CGSize(width: 38.5, height: 40.5)
        }
    }

    /// How round its corners are. The open one is a pill.
    var corner: CGFloat? { self == .open ? nil : self == .slit ? 0 : Self.line / 2 }

    /// As it shows at `at`, in points. Lines keep their weight however far the eye has turned away or closed.
    func drawn(_ at: GrokBotEyePose, right: Bool) -> CGPath? {
        guard self != .open, at.width > 0, at.height > 0 else { return nil }
        let size = size(0), u = Sooty.unit, sx = at.width / size.width * (right ? -1 : 1), sy = at.height / size.height
        let p = CGMutablePath(), t = CGAffineTransform(translationX: at.mid.x, y: at.mid.y).scaledBy(x: sx, y: sy)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch self {
        case .open: return nil
        case .smile: p.move(to: point(-17, -9), transform: t); p.addQuadCurve(to: point(17, -9), control: point(0, 27), transform: t)
        case .slit:
            p.move(to: point(-20, 4.55), transform: t)
            p.addQuadCurve(to: point(20, 4.55), control: point(0, 11.35), transform: t)
            p.addQuadCurve(to: point(-20, 4.55), control: point(0, -20.45), transform: t)
            p.closeSubpath()
            return p
        case .clench: p.addLines(between: [point(-14, 15), point(14, 0), point(-14, -15)], transform: t)
        }
        return p.copy(strokingWithWidth: Self.line * u, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }
}

enum Sooty {
    /// Points per Aora Bot unit. The outline's smallest enclosing circle is 124 units across the radius, and it
    /// fills the button's 57 pt circle, so a tilt never leaves it.
    static let unit: CGFloat = 28.5 / 124
    /// The face sits a little right of the middle.
    static let faceX: CGFloat = 3.3 * unit
    /// The largest circle around the middle that stays inside the outline.
    static let innerRadius: CGFloat = 25.3
    static let moodDuration: TimeInterval = 0.2
    static let hopDuration: TimeInterval = 0.3
    static let dotPeriod: TimeInterval = 1.2

    /// The body around (0, 0), in points, y up.
    static let outline: CGPath = {
        let svg = "M46.6 16.2Q53.6 16.2 60.4 17.6L63 18.1Q69.8 19.6 73.9 25.3L75.3 27.3Q79.4 33 83.2 38.9L84.9 41.3Q88.7 47.2 86.8 53.9L86 56.7Q84.1 63.5 80.8 69.7L79.8 71.7Q76.5 77.8 70 80.5L68.1 81.3Q61.6 84 55.1 86.4L52.7 87.3Q46.2 89.8 39.9 86.8L37.5 85.7Q31.2 82.7 25.4 78.8L23 77.1Q17.2 73.2 16.4 66.2L16.1 63.3Q15.3 56.3 15.1 49.3L15.1 47.2Q14.9 40.2 18.9 34.5L20.2 32.6Q24.2 26.9 29.6 22.4L31.6 20.7Q37 16.3 44 16.2Z"
        let scale: CGFloat = 28.5 / 37.46 // the outline comes in a 100-unit box, y down, with its middle at (50.2, 52.55)
        let path = CGMutablePath()
        let scanner = Scanner(string: svg)
        func point() -> CGPoint {
            let x = scanner.scanDouble() ?? 0, y = scanner.scanDouble() ?? 0
            return CGPoint(x: (x - 50.2) * scale, y: (52.55 - y) * scale)
        }
        while let command = scanner.scanCharacter() {
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "Q": let c = point(); path.addQuadCurve(to: point(), control: c)
            default: path.closeSubpath()
            }
        }
        return path
    }()

    /// Thinking: three dots climbing out of the top right. A little further out than Aora Bot's, so the tilted
    /// body doesn't cover the first one.
    static let dots: [(center: CGPoint, radius: CGFloat)] = [(90, 90, 5.3), (108, 109, 7.5), (129, 131, 9.8)]
        .map { (CGPoint(x: $0.0 * unit, y: $0.1 * unit), $0.2 * unit) }

    /// How far dot `i` is through its beat, 0 to 1.
    static func dotLevel(_ i: Int, at time: TimeInterval) -> CGFloat {
        if GrokBotGlobe.reduceMotion { return 1 }
        return CGFloat(0.5 - 0.5 * cos(2 * Double.pi * (time - 0.2 * Double(i)) / dotPeriod))
    }

    /// Surprised: three short strokes fanning off the top right, around `strokesCenter`.
    static let strokesCenter = CGPoint(x: 97 * unit, y: 95.7 * unit)
    static let strokeWidth: CGFloat = 7.8 * unit
    static let strokes: CGPath = {
        let path = CGMutablePath()
        for (a, b) in [((69.6, 114.0), (75.3, 137.0)), ((92.7, 99.5), (112.9, 116.8)), ((101.3, 73.5), (124.4, 76.4))] {
            path.move(to: CGPoint(x: (a.0 - 97) * unit, y: (a.1 - 95.7) * unit))
            path.addLine(to: CGPoint(x: (b.0 - 97) * unit, y: (b.1 - 95.7) * unit))
        }
        return path
    }()
}
