struct VoiceError:LocalizedError { let errorDescription:String?; init(_ message:String){errorDescription=message} }
let defaults = UserDefaults(suiteName:"local.clipshelf.fixture."+UUID().uuidString)!
class Fixture:URLProtocol {
    static var requests = 0
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests += 1
        let d = Self.requests == 1 ? Data("bad".utf8) : try! Data(contentsOf:URL(fileURLWithPath:".build/speech/"+ModelFile.name),options:.mappedIfSafe)
        client!.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:["Content-Length":String(d.count)])!,cacheStoragePolicy:.notAllowed)
        client!.urlProtocol(self,didLoad:d)
        client!.urlProtocolDidFinishLoading(self)
    }
}
let config = URLSessionConfiguration.ephemeral
config.protocolClasses = [Fixture.self]
let fixtureSession = URLSession(configuration:config)
Task { @MainActor in
    let m = SpeechModel.shared
    precondition(!m.ready && Fixture.requests == 0)
    m.enable()
    while m.progress != nil { try await Task.sleep(nanoseconds:20_000_000) }
    precondition(!m.ready && !m.status.isEmpty)
    m.enable()
    while m.progress != nil { try await Task.sleep(nanoseconds:20_000_000) }
    guard m.ready else { print(m.status); exit(1) }
    m.disable()
    precondition(m.installed && !m.ready)
    m.enable()
    precondition(m.ready && Fixture.requests == 2)
    m.remove()
    precondition(!m.installed && !FileManager.default.fileExists(atPath:ModelFile.destination.path))
    print("Offline URLSession fixture passed: no startup transfer, invalid download, retry, reuse, model removal")
    exit(0)
}
RunLoop.main.run(until:Date().addingTimeInterval(25))
exit(2)
