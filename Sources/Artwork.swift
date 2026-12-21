import QuickLookThumbnailing
import SwiftUI
import ImageIO

struct Lift: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? -0.08 : 0)
            .scaleEffect(configuration.isPressed && !reduced ? 0.975 : 1)
            .animation(reduced ? nil : .snappy(duration:0.2),value:configuration.isPressed)
    }
}

struct PlatformMark: View {
    let name:String
    var size:CGFloat = 28
    private var color:Color {
        switch name {
        case "YouTube","YouTube Music","Pinterest": return Color(red:0.94,green:0.04,blue:0.17)
        case "Instagram": return .pink
        case "Reddit","SoundCloud": return Color(red:1,green:0.31,blue:0.04)
        case "Facebook","LinkedIn": return .blue
        case "Twitch": return .purple
        case "Snapchat": return .yellow
        case "Spotify": return Color(red:0.12,green:0.83,blue:0.38)
        case "Vimeo": return .cyan
        default: return .black
        }
    }
    var body:some View {
        ZStack {
            if name == "Instagram" {
                LinearGradient(colors:[.purple,.pink,.orange,.yellow],startPoint:.topTrailing,endPoint:.bottomLeading)
            } else { Rectangle().fill(color.gradient) }
            switch name {
            case "YouTube":
                RoundedRectangle(cornerRadius:4).fill(.white).frame(width:22,height:15)
                Image(systemName:"play.fill").font(.system(size:8)).foregroundStyle(color)
            case "YouTube Music": Image(systemName:"play.circle")
            case "Instagram":
                RoundedRectangle(cornerRadius:5).stroke(lineWidth:2).frame(width:19,height:19)
                Circle().stroke(lineWidth:2).frame(width:9)
                Circle().frame(width:2.6).offset(x:5.8,y:-5.8)
            case "Spotify":
                ForEach(0..<3,id:\.self) { i in
                    Path { p in
                        let y = CGFloat(i)*5+11
                        p.move(to:CGPoint(x:6+CGFloat(i),y:y))
                        p.addQuadCurve(to:CGPoint(x:26-CGFloat(i),y:y+2),control:CGPoint(x:16,y:y-3))
                    }.stroke(.black,style:StrokeStyle(lineWidth:3-CGFloat(i)*0.45,lineCap:.round))
                }
            case "SoundCloud": Image(systemName:"waveform")
            case "Snapchat":
                let ghost = Path { p in
                    p.move(to:CGPoint(x:9,y:14))
                    p.addCurve(to:CGPoint(x:23,y:14),control1:CGPoint(x:7,y:1),control2:CGPoint(x:25,y:1))
                    for (x,y) in [(26,13),(24,17),(28,22),(24,23),(23,25),(20,24),(16,27),(12,24),(9,25),(8,23),(4,22),(8,17),(6,13)] {
                        p.addLine(to:CGPoint(x:x,y:y))
                    }
                    p.closeSubpath()
                }
                ghost.fill(.white)
                ghost.stroke(.black,style:StrokeStyle(lineWidth:1.5,lineJoin:.round))
            case "Twitch":
                Image(systemName:"bubble.left.fill")
                Image(systemName:"pause.fill").font(.system(size:9)).foregroundStyle(color).offset(y:-1)
            case "Reddit":
                Capsule().frame(width:24,height:7)
                Ellipse().frame(width:20,height:15).offset(y:1)
                Image(systemName:"face.smiling").foregroundStyle(color).font(.system(size:13)).offset(y:1)
                Path { p in
                    p.move(to:CGPoint(x:16,y:10))
                    p.addLine(to:CGPoint(x:18,y:5))
                    p.addLine(to:CGPoint(x:24,y:7))
                }.stroke(lineWidth:1.5)
                Circle().frame(width:4).offset(x:8,y:-9)
            default:
                Text(["LinkedIn":"in","Pinterest":"P","Facebook":"f","Vimeo":"v","X":"𝕏"][name] ?? "")
                    .font(.system(size:21,weight:.heavy,design:.rounded))
            }
        }.font(.system(size:18,weight:.semibold)).foregroundStyle(.white)
            .frame(width:32,height:32).clipShape(RoundedRectangle(cornerRadius:8,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:8).stroke(.white.opacity(0.18),lineWidth:0.8))
            .scaleEffect(size/32).frame(width:size,height:size).accessibilityLabel(name).help(name)
    }
}

struct PlatformStrip: View {
    @State private var hovered:String?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        HStack(spacing:0) {
            ForEach(["YouTube","YouTube Music","Spotify"] + MediaSite.all.map(\.name).filter { !["YouTube","Spotify"].contains($0) },id:\.self) { name in
                PlatformMark(name:name,size:30)
                    .scaleEffect(!reduced && hovered == name ? 1.22 : 1)
                    .offset(y:!reduced && hovered == name ? -4 : 0)
                    .opacity(hovered == nil || hovered == name ? 1 : 0.68)
                    .frame(maxWidth:.infinity).frame(height:44).contentShape(Rectangle())
                    .onHover { on in if on { hovered = name } else if hovered == name { hovered = nil } }
            }
        }.animation(reduced ? nil : .spring(duration:0.24,bounce:0.26),value:hovered)
    }
}

struct DownloadIllustration: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var open = false
    var body:some View {
        ZStack {
            Ellipse().fill(purple.opacity(0.19)).frame(width:254,height:90).blur(radius:35)
            ZStack {
                LinearGradient(colors:[.pink,.orange],startPoint:.top,endPoint:.bottomTrailing)
                Image(systemName:"music.note").font(.system(size:36,weight:.bold)).offset(x:-12)
            }.frame(width:88,height:94).clipShape(RoundedRectangle(cornerRadius:18))
                .rotationEffect(.degrees(open ? -14 : 0)).offset(x:open ? -77 : 0,y:5)
            ZStack {
                LinearGradient(colors:[.cyan,.blue,.indigo],startPoint:.topLeading,endPoint:.bottomTrailing)
                Image(systemName:"waveform").font(.system(size:38,weight:.medium)).offset(x:12)
            }.frame(width:90,height:92).clipShape(RoundedRectangle(cornerRadius:18))
                .rotationEffect(.degrees(open ? 14 : 0)).offset(x:open ? 77 : 0,y:5)
            ZStack {
                LinearGradient(colors:[.indigo,.purple,.pink,.orange],startPoint:.top,endPoint:.bottom)
                Circle().fill(.yellow.opacity(0.89)).frame(width:36).offset(x:33,y:-9)
                ForEach(0..<3,id:\.self) { n in
                    Path { path in
                        path.move(to:CGPoint(x:0,y:44+n*17))
                        path.addCurve(to:CGPoint(x:155,y:52+n*14),control1:CGPoint(x:60,y:100-n*16),control2:CGPoint(x:98,y:8+n*36))
                        path.addLine(to:CGPoint(x:155,y:110))
                        path.addLine(to:CGPoint(x:0,y:110))
                    }.fill([Color.indigo.opacity(0.75),Color(red:0.2,green:0.13,blue:0.56),Color(red:0.1,green:0.07,blue:0.32)][n])
                }
                Image(systemName:"play.fill").font(.system(size:19)).padding(14).background(.white.opacity(0.22),in:Circle())
            }.frame(width:154,height:104).clipShape(RoundedRectangle(cornerRadius:20))
                .overlay(RoundedRectangle(cornerRadius:20).stroke(.white.opacity(0.34)))
                .shadow(color:.black.opacity(0.27),radius:10,y:6)
            Image(systemName:"arrow.down").font(.system(size:22,weight:.bold))
                .symbolEffect(.bounce,options:.repeating.speed(0.45),isActive:!reduced)
                .frame(width:45,height:45).background(accent.gradient,in:Circle())
                .overlay(Circle().stroke(.white.opacity(0.55))).shadow(color:accent.opacity(0.4),radius:8,y:4)
                .offset(x:58,y:43)
        }.foregroundStyle(.white).frame(maxWidth:.infinity).frame(height:156)
            .onAppear { withAnimation(reduced ? nil : .spring(duration:0.6,bounce:0.24)) { open = true } }
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

enum Artwork {
    static func url(_ thumbnail:String?,source:String) -> URL? {
        if let thumbnail, let url = URL(string:thumbnail), url.scheme == "https",url.host != nil { return url }
        guard MediaSite.match(source)?.name == "YouTube",let parts = URLComponents(string:source) else { return nil }
        let id = parts.queryItems?.first(where:{$0.name == "v"})?.value ?? parts.path.split(separator:"/").last.map(String.init) ?? ""
        guard id.range(of:"^[A-Za-z0-9_-]{11}$",options:.regularExpression) != nil else { return nil }
        return URL(string:"https://i.ytimg.com/vi/"+id+"/mqdefault.jpg")
    }
    static let cache: NSCache<NSURL,CGImage> = {
        let cache = NSCache<NSURL,CGImage>()
        cache.totalCostLimit = 24*1024*1024
        return cache
    }()
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 12
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration:config)
    }()
    static func load(_ url:URL) async -> CGImage? {
        if let image = cache.object(forKey:url as NSURL) { return image }
        guard let (data,response) = try? await session.data(from:url),!Task.isCancelled,
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData,nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:480] as CFDictionary) else { return nil }
        let image = cg
        cache.setObject(image,forKey:url as NSURL,cost:cg.bytesPerRow*cg.height)
        return image
    }
}

struct Cover: View {
    var thumbnail:String? = nil
    var source:String = ""
    var width:CGFloat = 100
    var height:CGFloat = 60
    var symbol:String = "play.fill"
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var image:NSImage?
    @State private var hover = false
    var body:some View {
        let url = Artwork.url(thumbnail,source:source)
        ZStack {
            LinearGradient(colors:[.indigo,accent,.purple],startPoint:.topLeading,endPoint:.bottomTrailing)
            if let image {
                Image(nsImage:image).resizable().scaledToFill()
                    .scaleEffect(hover && !reduced ? 1.07 : 1)
                    .transition(.opacity)
            } else if let site = MediaSite.match(source) {
                PlatformMark(name:site.name,size:min(32,height*0.64))
            } else { Image(systemName:symbol).font(.system(size:min(24,height*0.45))).foregroundStyle(.white) }
        }.frame(width:width,height:height)
            .clipShape(RoundedRectangle(cornerRadius:min(13,height*0.22),style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:min(13,height*0.22)).stroke(.white.opacity(0.14)))
            .onHover { hover = $0 }.animation(reduced ? nil : .easeOut(duration:0.28),value:hover)
            .task(id:url) {
                image = nil
                guard let url,let loaded = await Artwork.load(url),!Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeOut(duration:0.25)) { image = NSImage(cgImage:loaded,size:.zero) }
            }.accessibilityHidden(true)
    }
}

struct JobArtwork:View {
    @ObservedObject var job:Export
    @Environment(\.accessibilityReduceMotion) private var reduced
    var compact = false
    var icon:String {
        switch job.state {
        case .saved:return "checkmark"
        case .failed:return "exclamationmark"
        case .paused:return "pause.fill"
        case .cancelled,.stopping:return "xmark"
        case .pending,.recovered:return "clock"
        case .running:return job.rendering ? "waveform" : "arrow.down"
        }
    }
    var body:some View {
        let download = job.recipe["action"] == "download"
        let src = download ? job.recipe["source"] ?? "" : ""
        Group {
            if download {
                Cover(thumbnail:job.recipe["artwork"],source:src,width:compact ? 58 : 112,height:compact ? 36 : 64)
            } else {
                LocalCover(path:job.recipe["source"] ?? "",width:compact ? 44 : 66,height:compact ? 36 : 64)
            }
        }
            .overlay(alignment:.bottomTrailing) {
                Image(systemName:icon).font(.system(size:compact ? 10 : 12,weight:.bold))
                    .foregroundStyle(.white).contentTransition(reduced ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.pulse,isActive:job.state == .running && !reduced)
                    .frame(width:compact ? 19 : 25,height:compact ? 19 : 25)
                    .background(job.state == .saved ? Color.green : job.state == .failed ? .red : accent,in:Circle())
                    .overlay(Circle().stroke(paper,lineWidth:2)).offset(x:4,y:3)
            }.animation(reduced ? nil : .spring(duration:0.3),value:job.state)
            .padding(.trailing,5).accessibilityHidden(true)
    }
}

struct TransferBar: View {
    let value:Double?
    let running:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment:.leading) {
                Capsule().fill(muted.opacity(0.2))
                if let value {
                    Capsule().fill(LinearGradient(colors:[accent,purple,.cyan],startPoint:.leading,endPoint:.trailing))
                        .frame(width:w*max(0,min(1,value)))
                        .animation(reduced ? nil : .easeOut(duration:0.26),value:value)
                } else if running && !reduced {
                    PhaseAnimator([false,true]) { step in
                        Capsule().fill(purple.gradient).frame(width:w*0.34).offset(x:step ? w*0.66 : 0)
                    } animation:{ _ in .easeInOut(duration:1.1) }
                } else { Capsule().fill(purple.opacity(0.35)) }
            }
        }.frame(height:6).accessibilityElement().accessibilityLabel("Progress")
            .accessibilityValue(value.map { $0.formatted(.percent) } ?? (running ? "In progress" : "Paused"))
    }
}

struct LocalCover: View {
    let path:String
    let width:CGFloat
    let height:CGFloat
    @State private var preview:NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        ZStack {
            lilac
            if let preview {
                Image(nsImage:preview).resizable().scaledToFill().transition(.opacity)
            } else {
                Image(systemName:"doc.fill").font(.title3).foregroundStyle(purple)
            }
        }.frame(width:width,height:height)
            .clipShape(RoundedRectangle(cornerRadius:min(11,height*0.2)))
            .accessibilityHidden(true)
            .task(id:path) {
                preview = nil
                guard path.hasPrefix("/"),FileManager.default.fileExists(atPath:path) else { return }
                let request = QLThumbnailGenerator.Request(fileAt:URL(fileURLWithPath:path),
                    size:CGSize(width:width,height:height),scale:2,representationTypes:.thumbnail)
                guard let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request),
                    !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeOut(duration:0.2)) { preview = result.nsImage }
            }
    }
}
