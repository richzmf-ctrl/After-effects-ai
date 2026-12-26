import Foundation

/// In-place radix-2 FFT; size must be a power of two.
struct FFT {
    let n: Int
    private let cosT: [Float], sinT: [Float], rev: [Int]

    init(_ n: Int) {
        precondition(n > 1 && n & (n - 1) == 0)
        self.n = n
        cosT = (0..<n / 2).map { Float(cos(-2 * .pi * Double($0) / Double(n))) }
        sinT = (0..<n / 2).map { Float(sin(-2 * .pi * Double($0) / Double(n))) }
        let bits = n.trailingZeroBitCount
        rev = (0..<n).map { i in (0..<bits).reduce(0) { $0 | (((i >> $1) & 1) << (bits - 1 - $1)) } }
    }

    func magnitudes(_ input: [Float]) -> [Float] {
        var re = [Float](repeating: 0, count: n), im = re
        for i in 0..<n { re[rev[i]] = input[i] }
        re.withUnsafeMutableBufferPointer { re in
            im.withUnsafeMutableBufferPointer { im in
                var size = 2
                while size <= n {
                    let half = size / 2, step = n / size
                    var i = 0
                    while i < n {
                        for k in 0..<half {
                            let c = cosT[k * step], s = sinT[k * step], j = i + k, m = j + half
                            let tr = re[m] * c - im[m] * s, ti = re[m] * s + im[m] * c
                            re[m] = re[j] - tr; im[m] = im[j] - ti
                            re[j] += tr; im[j] += ti
                        }
                        i += size
                    }
                    size *= 2
                }
            }
        }
        return (0...n / 2).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }
    }
}
