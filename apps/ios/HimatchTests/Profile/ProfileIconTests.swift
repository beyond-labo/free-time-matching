import Foundation
import Testing
import UIKit
@testable import Himatch

@Suite("Profile icon")
struct ProfileIconTests {
    @Test("アイコンのキーは、テンプレート・色付き・画像のどれも往復で変わらない", arguments: [
        ("leaf.fill", ProfileIcon.template(.leaf, .indigo)),
        ("figure.run#pink", .template(.running, .pink)),
        ("image:9e26166a-a14a-4933-a953-199798829ab5", .image(UUID(uuidString: "9E26166A-A14A-4933-A953-199798829AB5")!)),
    ])
    func keyRoundTrip(key: String, icon: ProfileIcon) {
        #expect(ProfileIcon(key: key) == icon)
        #expect(icon.key == key)
    }

    @Test("知らないキーはアイコンにしない", arguments: [
        "", "person.crop.circle", "leaf.fill#", "leaf.fill#black", "leaf.fill#indigo", "image:", "image:1",
    ])
    func unknownKeys(key: String) {
        #expect(ProfileIcon(key: key) == nil)
    }

    @Test("写真は中央を切り抜いた 320 四方の JPEG になる", arguments: [
        CGSize(width: 900, height: 600), CGSize(width: 600, height: 900), CGSize(width: 40, height: 40),
    ])
    func preparedPhoto(size: CGSize) throws {
        let jpeg = try #require(ProfileImageCodec.prepare(photo(size: size)))
        #expect(jpeg.count <= ProfileImageCodec.maximumBytes)
        let image = try #require(ProfileImageCodec.decode(jpeg))
        #expect(image.size == CGSize(width: 320, height: 320))
        // Red in the middle, blue at the sides that are cut off.
        let pixel = try centerAndCornerPixels(image)
        #expect(pixel.center.red > 200 && pixel.center.blue < 60)
        if size.width != size.height { #expect(pixel.corner.red > 200 && pixel.corner.blue < 60) }
    }

    @Test("細かい模様の写真も上限の大きさに収まる")
    func noisyPhotoFits() throws {
        var generator = SystemRandomNumberGenerator()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let noise = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 320), format: format).pngData { context in
            for x in 0..<320 {
                for y in 0..<320 {
                    UIColor(hue: .random(in: 0...1, using: &generator), saturation: 1, brightness: 1, alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
        let jpeg = try #require(ProfileImageCodec.prepare(noise))
        #expect(jpeg.count <= ProfileImageCodec.maximumBytes)
    }

    @Test("画像でないデータや大きすぎる画像は表示しない")
    func rejectsUnusableImages() throws {
        #expect(ProfileImageCodec.prepare(Data("text".utf8)) == nil)
        #expect(ProfileImageCodec.decode(Data("text".utf8)) == nil)
        #expect(ProfileImageCodec.decode(photo(size: CGSize(width: 20, height: 20))) == nil, "PNG")
        let wide = try #require(UIImage(data: photo(size: CGSize(width: 1_100, height: 10)))?.jpegData(compressionQuality: 0.5))
        #expect(ProfileImageCodec.decode(wide) == nil)
    }

    @MainActor
    @Test("同じ画像は一度だけ読み込み、失敗したものは次の表示で読み直す")
    func storeLoadsOnce() async throws {
        let jpeg = try #require(ProfileImageCodec.prepare(photo(size: CGSize(width: 40, height: 40))))
        let calls = Calls()
        let store = ProfileImageStore { _ in await calls.next() == 1 ? nil : jpeg }
        let id = UUID()

        #expect(await store.image(id) == nil)
        async let first = store.image(id)
        async let second = store.image(id)
        let images = await [first, second]
        #expect(images.allSatisfy { $0 != nil })
        #expect(store.cached(id) != nil)
        #expect(await calls.count == 2)
    }

    private actor Calls {
        private(set) var count = 0
        func next() -> Int { count += 1; return count }
    }

    /// Blue, with a red square in the center as large as the short side.
    private func photo(size: CGSize) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let side = min(size.width, size.height)
            UIColor.red.setFill()
            context.fill(CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side))
        }
    }

    private func centerAndCornerPixels(
        _ image: UIImage
    ) throws -> (center: (red: UInt8, blue: UInt8), corner: (red: UInt8, blue: UInt8)) {
        let source = try #require(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: source.width * source.height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: source.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        func pixel(_ x: Int, _ y: Int) -> (red: UInt8, blue: UInt8) {
            let offset = (y * source.width + x) * 4
            return (bytes[offset], bytes[offset + 2])
        }
        return (pixel(source.width / 2, source.height / 2), pixel(8, 8))
    }
}
