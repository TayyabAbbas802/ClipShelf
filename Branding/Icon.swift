import AppKit
let s=CGColorSpace(name:CGColorSpace.sRGB)!
let context = CGContext(data:nil,width:2048,height:2048,bitsPerComponent:8,bytesPerRow:0,space:s,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
let c=context
c.translateBy(x:0,y:2048); c.scaleBy(x:2,y:-2)
func color(_ v:Int,_ a:CGFloat=1)->CGColor {
    CGColor(colorSpace:s,components:[CGFloat(v>>16)/255,CGFloat((v>>8)&255)/255,CGFloat(v&255)/255,a])!
}
func point(_ x:CGFloat,_ y:CGFloat)->CGPoint {CGPoint(x:x,y:y)}
func grad(_ p:CGPath,_ list:[Int],_ a:CGPoint,_ b:CGPoint,_ opacity:CGFloat=1) {
    c.saveGState(); c.addPath(p); c.clip()
    let g=CGGradient(colorsSpace:s,colors:list.map{color($0,opacity)} as CFArray,locations:nil)!
    c.drawLinearGradient(g,start:a,end:b,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    c.restoreGState()
}
func glow(_ path:CGPath,_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ v:Int,_ alpha:CGFloat) {
    c.saveGState();c.addPath(path);c.clip()
    let g=CGGradient(colorsSpace:s,colors:[color(v,alpha),color(v,0)] as CFArray,locations:nil)!
    c.drawRadialGradient(g,startCenter:point(x,y),startRadius:0,endCenter:point(x,y),endRadius:r,options:[])
    c.restoreGState()
}
func shadow(_ p:CGPath,_ dy:CGFloat,_ blur:CGFloat,_ alpha:CGFloat,_ v:Int=0x001651) {
    c.saveGState();c.setShadow(offset:CGSize(width:0,height:-dy*2),blur:blur*2,color:color(v,alpha))
    c.setFillColor(color(v).copy(alpha:1)!);c.addPath(p);c.fillPath();c.restoreGState()
}
func edge(_ p:CGPath,_ width:CGFloat,_ v:Int,_ alpha:CGFloat) {
    c.setStrokeColor(color(v,alpha));c.setLineWidth(width);c.addPath(p);c.strokePath()
}
func round(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat)->CGPath {
    CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil)
}
let tile=CGMutablePath()
tile.move(to:point(512,100))
for i in 0..<4 {
    let transform=CGAffineTransform(translationX:512,y:512).rotated(by:CGFloat(i)*CGFloat.pi/2).translatedBy(x:-512,y:-512)
    func q(_ x:CGFloat,_ y:CGFloat)->CGPoint {point(x,y).applying(transform)}
    tile.addLine(to:q(636,100))
    tile.addCurve(to:q(860,164),control1:q(759,100),control2:q(814,118))
    tile.addCurve(to:q(924,388),control1:q(906,210),control2:q(924,265))
    tile.addLine(to:q(924,512))
}
tile.closeSubpath()
shadow(tile,12,19,0.21,0x263e48)
grad(tile,[0xffffff,0xf4fafc,0xe1edf1,0xf7fcfd],point(500,103),point(510,927))
glow(tile,478,760,420,0x8ed5ed,0.46)
func rim(_ path:CGPath) {
    c.saveGState();c.addPath(path);c.clip()
    edge(path,22,0xffffff,0.12)
    edge(path,9,0xffffff,0.3)
    edge(path,4,0xffffff,0.83)
    c.restoreGState()
}
rim(tile)
let back=round(248,216,404,464,96)
shadow(back,19,29,0.24,0x006374)
grad(back,[0x57efde,0x00c6c4,0x009194],point(337,220),point(547,650))
glow(back,262,241,195,0xd4ffff,0.58)
rim(back)
let front=round(371,345,404,464,96)
shadow(front,24,34,0.32,0x005587)
grad(front,[0x49ccff,0x0096ff,0x0066dc],point(684,358),point(480,803))
c.saveGState();c.addPath(front);c.clip()
c.setShadow(offset:.zero,blur:38,color:color(0x004890,0.6))
grad(back,[0x009ddc,0x006fc6,0x0058bf],point(415,344),point(603,680))
c.restoreGState()
glow(front,402,355,238,0x61ecff,0.53)
glow(front,785,791,254,0x00ceff,0.48)
rim(front)
for i in 0..<3 {
    let y=CGFloat(476+80*i)
    let bar=round(451,y,i==2 ? 156:244,38,19)
    shadow(bar,4,7,0.18,0x005489)
    grad(bar,[0xffffff,0xe9fcff],point(460,y),point(460,y+38))
}
let art=c.makeImage()!
for px in [16,32,64,128,256,512,1024] {
    let out=CGContext(data:nil,width:px,height:px,bitsPerComponent:8,bytesPerRow:0,space:s,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    out.interpolationQuality = .high
    out.draw(art,in:CGRect(x:0,y:0,width:px,height:px))
    let rep=NSBitmapImageRep(cgImage:out.makeImage()!)
    try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"icon-\(px).png"))
}
