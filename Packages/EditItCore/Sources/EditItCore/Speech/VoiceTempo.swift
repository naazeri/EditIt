import Accelerate

/// Makes a voice faster or slower without touching its pitch or colour.
///
/// It drops or repeats short stretches of the sound itself, each joined where the waves match best
/// (WSOLA). The system's time-pitch unit rebuilds the sound from its frequencies instead, which
/// suits music but leaves a voice thin.
public enum VoiceTempo {
    /// `sound` played `speed` times as fast; the result has `sound.count / speed` samples.
    public static func change(_ sound: [Float], speed: Double, rate: Double) -> [Float] {
        let count = Int((Double(sound.count) / speed).rounded())
        // 20 ms pieces that overlap by half, moved by up to 10 ms: a whole wave of a deep voice.
        let hop = Int(rate * 0.010), size = hop * 2, reach = Int(rate * 0.010)
        guard speed != 1, sound.count > size * 2, count > 0 else { return sound }

        let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        // Room to look around in at both ends.
        let lead = reach, input = [Float](repeating: 0, count: lead) + sound + [Float](repeating: 0, count: size * 2 + reach * 2)
        var output = [Float](repeating: 0, count: count + size)
        var match = [Float](repeating: 0, count: reach * 2 + 1)
        // Where each run of `size` samples has how much energy.
        var energy = [Float](repeating: 0, count: reach * 2 + 1)

        input.withUnsafeBufferPointer { input in
            let base = input.baseAddress!
            var place = lead
            // The start is taken as it is: nothing comes before it to blend with.
            for i in 0..<hop { output[i] = base[place + i] }
            for i in hop..<size { output[i] = base[place + i] * window[i] }
            var start = hop
            while start < count {
                let target = lead + Int(Double(start) * speed)
                let next = base + place + hop
                let first = min(target - reach, input.count - size - reach * 2 - 1)
                vDSP_conv(base + first, 1, next, 1, &match, 1, vDSP_Length(match.count), vDSP_Length(size))
                var sum: Float = 0
                vDSP_svesq(base + first, 1, &sum, vDSP_Length(size))
                for i in 0..<energy.count {
                    energy[i] = sum
                    sum += base[first + i + size] * base[first + i + size] - base[first + i] * base[first + i]
                }
                var best = reach, score = -Float.infinity
                for i in 0..<match.count {
                    let s = match[i] / (max(energy[i], 0) + 1e-6).squareRoot()
                    if s > score { score = s; best = i }
                }
                place = first + best
                for i in 0..<min(size, output.count - start) { output[start + i] += base[place + i] * window[i] }
                start += hop
            }
        }
        output.removeLast(output.count - count)
        return output
    }
}
