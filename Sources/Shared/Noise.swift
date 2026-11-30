import Accelerate
import SwiftUI

/// Coloured noise for focus sessions, made on the Mac: random phases with the colour's spectrum, turned into sound by an
/// inverse FFT. The result repeats exactly, so it loops without a seam. Same recipes as web/public/js/noise.js.
enum Noise: String, CaseIterable, Identifiable {
    case red, green, blue, purple, pink, brown, black, white, violet, grey
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .red: Color(red: 0.85, green: 0.33, blue: 0.31); case .green: Color(red: 0.3, green: 0.69, blue: 0.43); case .blue: Color(red: 0.29, green: 0.53, blue: 0.91)
        case .purple: Color(red: 0.61, green: 0.35, blue: 0.82); case .pink: Color(red: 0.95, green: 0.55, blue: 0.69); case .brown: Color(red: 0.59, green: 0.38, blue: 0.24)
        case .black: .black; case .white: .white; case .violet: Color(red: 0.48, green: 0.29, blue: 0.88); case .grey: Color(white: 0.6)
        }
    }
    var text: String {
        switch self {
        case .red, .brown: "Power falls by 6 dB per octave, a deep rumble. Red and brown are two names for the same noise."
        case .green: "The middle frequencies around 500 Hz, like wind or distant water."
        case .blue: "Power rises by 3 dB per octave, a fine hiss."
        case .purple, .violet: "Power rises by 6 dB per octave, the sharpest hiss. Purple and violet are two names for the same noise."
        case .pink: "Power falls by 3 dB per octave, like steady rain."
        case .black: "Power falls by 9 dB per octave, so almost only the lowest rumble is left."
        case .white: "The same power at every frequency, like an untuned radio."
        case .grey: "Shaped so that every frequency sounds equally loud to the ear."
        }
    }

    /// A-weighting (how loud the ear finds a frequency), as an amplitude; 1 at 1 kHz.
    static func aWeight(_ f: Double) -> Double {
        let f2 = f * f, n = 12194.0 * 12194 * f2 * f2
        return n / ((f2 + 20.6 * 20.6) * ((f2 + 107.7 * 107.7) * (f2 + 737.9 * 737.9)).squareRoot() * (f2 + 12194.0 * 12194)) * 1.2589
    }
    /// The colour's amplitude at a frequency. Nothing outside what can be heard.
    func shape(_ f: Double) -> Double {
        guard f >= 20, f <= 20_000 else { return 0 }
        switch self {
        case .red, .brown: return 1 / f
        case .pink: return 1 / f.squareRoot()
        case .black: return pow(f, -1.5)
        case .blue: return f.squareRoot()
        case .purple, .violet: return f
        case .green: let o = log2(f / 500); return exp(-o * o / (2 * 1.1 * 1.1)) / f.squareRoot()
        case .grey: return 1 / max(Noise.aWeight(f), 0.05)   // (no more than 26 dB of lift at the ends)
        case .white: return 1
        }
    }

    /// Two channels of `2^bits` samples. One complex transform gives both: its real and imaginary parts are two
    /// independent noises of the same colour. Levelled by loudness, and never clipping.
    func samples(rate: Double = 44_100, bits: Int = 19) -> (left: [Float], right: [Float]) {
        let n = 1 << bits
        var re = [Double](repeating: 0, count: n), im = re
        var power = 0.0, heard = 0.0
        for k in 1..<n {
            let f = Double(min(k, n - k)) * rate / Double(n), a = shape(f)
            if a == 0 { continue }
            let p = Double.random(in: 0..<(2 * .pi)), w = a * Noise.aWeight(f)
            re[k] = a * cos(p); im[k] = a * sin(p)
            power += a * a; heard += w * w
        }
        if let setup = vDSP_create_fftsetupD(vDSP_Length(bits), FFTRadix(kFFTRadix2)) {
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var split = DSPDoubleSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                vDSP_fft_zipD(setup, &split, 1, vDSP_Length(bits), FFTDirection(kFFTDirection_Inverse))
            } }
            vDSP_destroy_fftsetupD(setup)
        }
        let rms = (power / 2).squareRoot(), gain = min(0.05 / (rms * (heard / power).squareRoot()), 0.2 / rms)
        func out(_ x: [Double]) -> [Float] { x.map { Float(max(-0.98, min(0.98, $0 * gain))) } }
        return (out(re), out(im))
    }
}
