import SwiftUI
import UIKit

/// 封面真取色（网易云 / Apple Music 式）：从封面图提取 2~3 个鲜艳主色，
/// 驱动播放页光晕、唱片描边、进度条与歌词渐变。提取在后台对 48×48
/// 缩略图做，结果按封面 URL 缓存；取不到（无封面/灰度图/下载失败）返回 nil，
/// 调用方回退到原有按歌曲哈希的配色。
enum CoverPaletteExtractor {
    private final class PaletteBox {
        let colors: [UIColor]
        init(_ colors: [UIColor]) { self.colors = colors }
    }

    private static let cache = NSCache<NSString, PaletteBox>()

    static func palette(forCover cover: String?) async -> [Color]? {
        guard let cover, let url = URL(string: cover) else { return nil }
        let key = cover as NSString
        if let box = cache.object(forKey: key) {
            return box.colors.map { Color(uiColor: $0) }
        }
        guard let image = await CoverImageCache.shared.image(for: url) else { return nil }
        // 像素运算放后台，主线程只收结果，避免切歌时掉帧
        let colors = await Task.detached(priority: .utility) {
            extractColors(from: image)
        }.value
        guard let colors, !colors.isEmpty else { return nil }
        cache.setObject(PaletteBox(colors), forKey: key)
        return colors.map { Color(uiColor: $0) }
    }

    /// 缩到 48×48 后按色相分 24 桶，权重 = 饱和度 × 亮度因子，
    /// 取权重最高且色相彼此拉开的桶，保证拿到的是封面里真正鲜艳的颜色，
    /// 而不是大面积的灰底。
    private static func extractColors(from image: UIImage) -> [UIColor]? {
        let side = 48
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let thumb = renderer.image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let cg = thumb.cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels, width: side, height: side,
            bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        struct Bucket { var weight = 0.0; var r = 0.0; var g = 0.0; var b = 0.0 }
        var buckets = [Bucket](repeating: Bucket(), count: 24)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255
            let g = Double(pixels[i + 1]) / 255
            let b = Double(pixels[i + 2]) / 255
            let (hue, sat, bri) = hsb(r: r, g: g, b: b)
            // 太灰、太暗、太白的像素不参与取色（背景/文字区）
            guard sat > 0.18, bri > 0.12, bri < 0.98 else { continue }
            let idx = min(23, Int(hue * 24))
            let weight = sat * (0.35 + bri)
            buckets[idx].weight += weight
            buckets[idx].r += r * weight
            buckets[idx].g += g * weight
            buckets[idx].b += b * weight
        }

        let ranked = buckets.enumerated()
            .filter { $0.element.weight > 0 }
            .sorted { $0.element.weight > $1.element.weight }
        guard !ranked.isEmpty else { return nil }

        var picked: [(bin: Int, color: UIColor)] = []
        for entry in ranked {
            // 与已选色相至少隔 2 个桶（30°），避免三个颜色长得一样
            let tooClose = picked.contains { pickedEntry in
                let diff = abs(pickedEntry.bin - entry.offset)
                return min(diff, 24 - diff) <= 2
            }
            if tooClose { continue }
            let bucket = entry.element
            let color = vibrantColor(
                r: bucket.r / bucket.weight,
                g: bucket.g / bucket.weight,
                b: bucket.b / bucket.weight)
            picked.append((entry.offset, color))
            if picked.count == 3 { break }
        }
        guard let first = picked.first else { return nil }
        var colors = picked.map { $0.color }
        // 封面颜色单一时，用同色系偏移补齐，保证渐变/光晕有层次
        if colors.count == 1 {
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
            first.color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
            colors.append(UIColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1),
                                  saturation: sat, brightness: bri, alpha: 1))
            colors.append(UIColor(hue: (hue + 0.92).truncatingRemainder(dividingBy: 1),
                                  saturation: sat, brightness: bri, alpha: 1))
        } else if colors.count == 2 {
            colors.append(colors[0])
        }
        return colors
    }

    /// 把提取色拉到深色 UI 上够亮够艳的区间，避免光晕糊成一团
    private static func vibrantColor(r: Double, g: Double, b: Double) -> UIColor {
        let (hue, sat, bri) = hsb(r: r, g: g, b: b)
        return UIColor(
            hue: CGFloat(hue),
            saturation: CGFloat(min(max(sat, 0.5), 0.92)),
            brightness: CGFloat(min(max(bri, 0.62), 0.96)),
            alpha: 1)
    }

    private static func hsb(r: Double, g: Double, b: Double) -> (hue: Double, sat: Double, bri: Double) {
        let maxV = max(r, g, b)
        let minV = min(r, g, b)
        let delta = maxV - minV
        var hue = 0.0
        if delta > 0 {
            if maxV == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxV == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        let sat = maxV == 0 ? 0 : delta / maxV
        return (hue, sat, maxV)
    }
}
