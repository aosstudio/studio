// SPDX-License-Identifier: Apache-2.0
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
let size = 1024
guard arguments.count == 3,
  let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, nil),
  let logo = CGImageSourceCreateImageAtIndex(source, 0, nil),
  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
  let canvas = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
  )
else {
  fatalError("Expected an input logo and an output PNG path")
}

let background = CGRect(x: 100, y: 100, width: 824, height: 824)
canvas.setFillColor(red: 0.94, green: 0.95, blue: 0.96, alpha: 1)
canvas.addPath(CGPath(roundedRect: background, cornerWidth: 182, cornerHeight: 182, transform: nil))
canvas.fillPath()

canvas.interpolationQuality = .high
canvas.draw(logo, in: CGRect(x: 120, y: 120, width: 784, height: 784))

guard let image = canvas.makeImage(),
  let output = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil
  )
else {
  fatalError("Cannot create the macOS icon PNG")
}
CGImageDestinationAddImage(output, image, nil)
guard CGImageDestinationFinalize(output) else {
  fatalError("Cannot write the macOS icon PNG")
}
