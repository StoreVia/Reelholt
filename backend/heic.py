from struct import pack, unpack_from

def box(tag, data):
    return pack(">I4s",len(data)+8,tag)+data

def encode(run, src, out):
    mp4 = out.with_suffix(".mp4")
    run("ffmpeg","-v","error","-i",str(src),"-frames:v","1","-an","-vf",
        "pad=ceil(iw/2)*2:ceil(ih/2)*2","-pix_fmt","yuv420p","-c:v","libx265",
        "-tag:v","hvc1","-x265-params","log-level=error","-crf","17",str(mp4))
    data = mp4.read_bytes()
    def extract(tag, start=0):
        index = data.index(tag,start)-4
        size = unpack_from(">I",data,index)[0]
        return data[index:index+size]
    sample = extract(b"mdat")[8:]
    config = extract(b"hvcC",data.index(b"stsd"))
    w,h = map(int,run("ffprobe","-v","error","-show_entries","stream=width,height",
                      "-of","csv=p=0",str(mp4)).split(","))
    zero = bytes(4)
    header = box(b"ftyp", b"heic"+zero+b"mif1heic")
    handler = box(b"hdlr",zero*2+b"pict"+zero*3+b"Reelholt\0")
    primary = box(b"pitm",zero+pack(">H",1))
    entry = box(b"infe",pack(">IHH",2<<24,1,0)+b"hvc1image\0")
    info = box(b"iinf",zero+pack(">H",1)+entry)
    props = box(b"ipco",config+box(b"ispe",zero+pack(">II",w,h))+box(b"pixi",zero+bytes([3,8,8,8])))
    associations = box(b"ipma",zero+pack(">IHBBBB",1,1,3,129,2,3))
    def meta(offset):
        location = box(b"iloc",zero+pack(">HHHHHII",0x4400,1,1,0,1,offset,len(sample)))
        return box(b"meta",zero+handler+primary+location+info+box(b"iprp",props+associations))
    out.write_bytes(header+meta(len(header)+len(meta(0))+8)+box(b"mdat",sample))
