import Vision
import CoreImage
import Foundation

do {
    let input = URL(fileURLWithPath: CommandLine.arguments[1])
    let output = URL(fileURLWithPath: CommandLine.arguments[2])
    guard let image = CIImage(contentsOf: input, options: [.applyOrientationProperty: true]) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let handler = VNImageRequestHandler(ciImage: image)
    let request = VNGenerateForegroundInstanceMaskRequest()
    try handler.perform([request])
    guard let mask = request.results?.first, !mask.allInstances.isEmpty else {
        FileHandle.standardError.write(Data("No foreground subject found. Try a clearer photo.".utf8))
        exit(1)
    }
    let result = try mask.generateMaskedImage(ofInstances: mask.allInstances, from: handler, croppedToInstancesExtent: false)
    var foreground = CIImage(cvPixelBuffer:result)
    if CommandLine.arguments.count > 3 {
        guard let background = CIImage(contentsOf:URL(fileURLWithPath:CommandLine.arguments[3]),options:[.applyOrientationProperty:true]) else { throw CocoaError(.fileReadCorruptFile) }
        let box = foreground.extent
        let scale = max(box.width/background.extent.width,box.height/background.extent.height)
        let scaled = background.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
        let centered = scaled.transformed(by:CGAffineTransform(translationX:box.midX-scaled.extent.midX,y:box.midY-scaled.extent.midY))
        foreground = foreground.composited(over:centered.cropped(to:box))
    }
    try CIContext().writePNGRepresentation(of: foreground, to: output, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
}
