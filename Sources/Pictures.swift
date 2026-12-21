import AppKit
import PDFKit
import ImageIO
import UniformTypeIdentifiers

enum PictureError:LocalizedError {
    case invalid
    var errorDescription:String? { "Could not decode or write this image or PDF." }
}
func image(_ path:String, limit:Int = 0) throws -> CGImage {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath:path) as CFURL,nil) else { throw PictureError.invalid }
    var options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true]
    if limit>0 { options[kCGImageSourceThumbnailMaxPixelSize] = limit }
    guard let value = CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else { throw PictureError.invalid }
    return value
}
func write(_ image:CGImage,_ url:URL,_ jpeg:Double? = nil) throws {
    let type = jpeg == nil ? UTType.png : .jpeg
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL,type.identifier as CFString,1,nil) else { throw PictureError.invalid }
    let options:[CFString:Any] = jpeg.map { [kCGImageDestinationLossyCompressionQuality:$0] } ?? [:]
    CGImageDestinationAddImage(dest,image,options as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw PictureError.invalid }
}
func palette(_ input:CGImage) throws -> String {
    var bytes = [UInt8](repeating:0,count:128*128*4)
    var counts = [Int:Int]()
    try bytes.withUnsafeMutableBytes { data in
        guard let ctx = CGContext(data:data.baseAddress,width:128,height:128,bitsPerComponent:8,bytesPerRow:512,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw PictureError.invalid }
        ctx.draw(input,in:CGRect(x:0,y:0,width:128,height:128))
    }
    for i in stride(from:0,to:bytes.count,by:4) where bytes[i+3]>220 {
        let rgb = Int(bytes[i])<<16 | Int(bytes[i+1])<<8 | Int(bytes[i+2])
        counts[rgb & 0xf0f0f0,default:0] += 1
    }
    return counts.sorted{$0.value>$1.value}.prefix(8).map{String(format:"#%06X",$0.key | 0x080808)}.joined(separator:"\n")
}
do {
    let args = CommandLine.arguments
    let out = URL(fileURLWithPath:args[2])
    switch args[1] {
    case "Images to PDF":
        let doc = PDFDocument()
        for path in args.dropFirst(5) {
            guard let page = PDFPage(image:NSImage(cgImage:try image(path),size:.zero)) else { throw PictureError.invalid }
            doc.insert(page,at:doc.pageCount)
        }
        guard doc.write(to:out) else { throw PictureError.invalid }
    case "PDF to images":
        guard let doc = PDFDocument(url:URL(fileURLWithPath:args[5])),doc.pageCount>0 else { throw PictureError.invalid }
        for i in 0..<doc.pageCount {
            try autoreleasepool {
                guard let page = doc.page(at:i) else { throw PictureError.invalid }
                let size = page.bounds(for:.mediaBox).size
                let scale = min(2,4096/max(size.width,size.height))
                let thumb = page.thumbnail(of:NSSize(width:size.width*scale,height:size.height*scale),for:.mediaBox)
                guard let img = thumb.cgImage(forProposedRect:nil,context:nil,hints:nil) else { throw PictureError.invalid }
                try write(img,out.appendingPathComponent(String(format:"page-%03d.png",i+1)))
            }
        }
    case "Crop image":
        let input = try image(args[5])
        let v = args[3].split(separator:",").compactMap { Double($0) }
        guard v.count == 4, v.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }),
              v[2]>0,v[3]>0,v[0]+v[2]<=1.000001,v[1]+v[3]<=1.000001 else { throw PictureError.invalid }
        let w = Double(input.width),h = Double(input.height)
        let width = max(1,(w*v[2]).rounded()),height = max(1,(h*v[3]).rounded())
        let bounds = CGRect(x:min(w-width,(w*v[0]).rounded()),y:min(h-height,(h*v[1]).rounded()),width:width,height:height)
        guard let cropped = input.cropping(to:bounds) else { throw PictureError.invalid }
        try write(cropped,out)
    case "Color palette":
        try palette(image(args[5],limit:256)).write(to:out,atomically:true,encoding:.utf8)
    default:
        let limit = args[1]=="Resize images" ? min(16384,max(1,Int(args[3]) ?? 1280)) : 0
        let quality = args[1]=="Compress images" ? (Double(args[4]) ?? 80)/100 : nil
        try write(image(args[5],limit:limit),out,quality)
    }
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
}
