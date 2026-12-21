import Foundation

func chunk(_ type:String, _ body:Data) -> Data {
    let length = UInt32(body.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of:length) { Data($0) } + body
}
let folder = URL(fileURLWithPath:CommandLine.arguments[1])
let types = [(16,"icp4","ic11"),(32,"icp5","ic12"),(128,"ic07","ic13"),
             (256,"ic08","ic14"),(512,"ic09","ic10")]
var icons = Data()
for (size,normal,retina) in types {
    for (suffix,type) in [("",normal),("@2x",retina)] {
        let file = folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        icons += chunk(type,try Data(contentsOf:file))
    }
}
try chunk("icns",icons).write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
