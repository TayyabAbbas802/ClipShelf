import AppKit
import CoreAudio
import AudioToolbox

struct VoiceError: LocalizedError {
    let errorDescription: String?
    init(_ message:String) { errorDescription = message }
}

@available(macOS 14.2, *)
final class WhatsAppAudio {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?
    private var file: ExtAudioFileRef?
    private let queue = DispatchQueue(label:"ClipShelf.WhatsApp")
    private var status: OSStatus = noErr
    private func check(_ code:OSStatus) throws {
        if code != noErr { throw VoiceError("WhatsApp audio is unavailable (\(code)). Check System Audio Recording permission in System Settings and try again.") }
    }
    static func processID(_ pid:pid_t) -> AudioObjectID {
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslatePIDToProcessObject,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var result:AudioObjectID = 0
        var size = UInt32(MemoryLayout.size(ofValue:result))
        var value = pid
        let code = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,UInt32(MemoryLayout<pid_t>.size),&value,&size,&result)
        return code == noErr ? result : 0
    }
    func start(url:URL) throws {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"net.whatsapp.WhatsApp").first else {
            throw VoiceError("Open the WhatsApp desktop app first.")
        }
        let process = Self.processID(app.processIdentifier)
        guard process != 0 else { throw VoiceError("Play and pause the note in WhatsApp once, then try again.") }
        let description = CATapDescription(monoMixdownOfProcesses:[process])
        description.isPrivate = true
        description.name = "ClipShelf • WhatsApp"
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description,&tap))
        var address = AudioObjectPropertyAddress(mSelector:kAudioTapPropertyFormat,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue:format))
        try check(AudioObjectGetPropertyData(tap,&address,0,nil,&size,&format))
        guard format.mBytesPerFrame > 0, format.mChannelsPerFrame == 1 else { throw VoiceError("Unexpected WhatsApp audio format.") }
        let config:[String:Any] = [
            kAudioAggregateDeviceNameKey:"ClipShelf Voice Note",
            kAudioAggregateDeviceUIDKey:UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey:true,
            kAudioAggregateDeviceTapAutoStartKey:true,
            kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:description.uuid.uuidString,kAudioSubTapDriftCompensationKey:true]]
        ]
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary,&device))
        var target = AudioStreamBasicDescription(mSampleRate:16000,mFormatID:kAudioFormatLinearPCM,
            mFormatFlags:kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,mBytesPerPacket:2,
            mFramesPerPacket:1,mBytesPerFrame:2,mChannelsPerFrame:1,mBitsPerChannel:16,mReserved:0)
        try check(ExtAudioFileCreateWithURL(url as CFURL,kAudioFileWAVEType,&target,nil,0,&file))
        guard let file else { throw VoiceError("Couldn’t create the recording.") }
        try check(ExtAudioFileSetProperty(file,kExtAudioFileProperty_ClientDataFormat,size,&format))
        try check(ExtAudioFileWriteAsync(file,0,nil))
        let stride = format.mBytesPerFrame
        try check(AudioDeviceCreateIOProcIDWithBlock(&callback,device,queue) { [weak self] _,input,_,_,_ in
            guard let self, self.status == noErr, let output = self.file, input.pointee.mNumberBuffers == 1 else { return }
            let frames = input.pointee.mBuffers.mDataByteSize / stride
            if frames > 0 { self.status = ExtAudioFileWriteAsync(output,frames,input) }
        })
        try check(AudioDeviceStart(device,callback))
    }
    @discardableResult func stop() -> Bool {
        if let callback {
            AudioDeviceStop(device,callback)
            AudioDeviceDestroyIOProcID(device,callback)
            self.callback = nil
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
        if let file {
            let result = ExtAudioFileDispose(file)
            if result != noErr { status = result }
            self.file = nil
        }
        return status == noErr
    }
    deinit { stop() }
}
