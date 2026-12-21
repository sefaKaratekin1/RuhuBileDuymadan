import AVFoundation
import Flutter
import UIKit
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let methodChannelName = "com.ruhubileduymadan/audio"
  private let eventChannelName = "com.ruhubileduymadan/audio_stream"

  private var audioChannel: FlutterMethodChannel?
  private var audioEventChannel: FlutterEventChannel?
  private let streamHandler = AudioStreamHandler()
  private lazy var audioEngine = UltrasonicAudioEngine(
    onPcmChunk: { [weak self] data in
      self?.streamHandler.emit(data: data)
    },
    onError: { [weak self] message in
      self?.streamHandler.emitError(message: message)
    }
  )
  private let documentPicker = DocumentPickerCoordinator()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let messenger = engineBridge.applicationRegistrar.messenger()

    let eventChannel = FlutterEventChannel(
      name: eventChannelName,
      binaryMessenger: messenger
    )
    eventChannel.setStreamHandler(streamHandler)
    audioEventChannel = eventChannel

    let methodChannel = FlutterMethodChannel(
      name: methodChannelName,
      binaryMessenger: messenger
    )
    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call: call, result: result)
    }
    audioChannel = methodChannel
  }

  private func handleMethodCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "requestMicrophonePermission":
      requestMicrophonePermission(result: result)

    case "getDeviceName":
      let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
      result(name.isEmpty ? "iPhone" : name)

    case "startListening":
      let started = audioEngine.startListening(sampleRate: 48000.0)
      result(started)

    case "stopListening":
      audioEngine.stopListening()
      result(nil)

    case "playPcm":
      guard let args = call.arguments as? [String: Any],
            let typedData = args["pcmBytes"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "INVALID_ARGS", message: "pcmBytes eksik.", details: nil))
        return
      }
      let sampleRate = (args["sampleRate"] as? NSNumber)?.doubleValue ?? 48000.0
      audioEngine.playPcm(data: typedData.data, sampleRate: sampleRate) { error in
        if let error = error {
          result(FlutterError(code: "PLAY_ERROR", message: error.localizedDescription, details: nil))
        } else {
          result(true)
        }
      }

    case "pickFile":
      DispatchQueue.main.async { [weak self] in
        guard let presenter = self?.topViewController() else {
          result(FlutterError(code: "NO_VC", message: "Dosya seçici açılamadı.", details: nil))
          return
        }
        self?.documentPicker.present(from: presenter, completion: result)
      }

    case "saveFile":
      guard let args = call.arguments as? [String: Any],
            let rawName = args["name"] as? String,
            let typedData = args["bytes"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "INVALID_ARGS", message: "Dosya bilgileri eksik.", details: nil))
        return
      }
      do {
        let location = try saveReceivedFile(name: rawName, data: typedData.data)
        result(location)
      } catch {
        result(FlutterError(code: "SAVE_ERROR", message: error.localizedDescription, details: nil))
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func requestMicrophonePermission(result: @escaping FlutterResult) {
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission { granted in
        DispatchQueue.main.async { result(granted) }
      }
    } else {
      AVAudioSession.sharedInstance().requestRecordPermission { granted in
        DispatchQueue.main.async { result(granted) }
      }
    }
  }

  private func saveReceivedFile(name: String, data: Data) throws -> String {
    let invalidChars = CharacterSet(charactersIn: "\\/:*?\"<>|")
    let cleaned = name.components(separatedBy: invalidChars).joined(separator: "_")
    let safeName = cleaned.isEmpty ? "alinan_dosya.bin" : cleaned

    let docsUrl = try FileManager.default.url(
      for: .documentDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    let appDir = docsUrl.appendingPathComponent("RuhuBileDuymadan", isDirectory: true)
    try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
    let targetUrl = appDir.appendingPathComponent(safeName)
    try data.write(to: targetUrl, options: .atomic)
    return "Dosyalar/RuhuBileDuymadan/\(safeName)"
  }

  private func topViewController() -> UIViewController? {
    let windowScene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first

    let root = windowScene?.windows.first { $0.isKeyWindow }?.rootViewController
      ?? windowScene?.windows.first?.rootViewController
    var current = root
    while let presented = current?.presentedViewController {
      current = presented
    }
    return current
  }
}

private class AudioStreamHandler: NSObject, FlutterStreamHandler {
  private var eventSink: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  func emit(data: Data) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(FlutterStandardTypedData(bytes: data))
    }
  }

  func emitError(message: String) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(FlutterError(code: "AUDIO_ERROR", message: message, details: nil))
    }
  }
}

private class UltrasonicAudioEngine {
  private let onPcmChunk: (Data) -> Void
  private let onError: (String) -> Void

  private let engine = AVAudioEngine()
  private let playerNode = AVAudioPlayerNode()
  private var isListening = false
  private var isPlayerAttached = false
  private var converter: AVAudioConverter?
  private var targetInt16Format: AVAudioFormat?

  init(
    onPcmChunk: @escaping (Data) -> Void,
    onError: @escaping (String) -> Void
  ) {
    self.onPcmChunk = onPcmChunk
    self.onError = onError
  }

  private func configureAudioSession(sampleRate: Double) throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(
      .playAndRecord,
      mode: .measurement,
      options: [.defaultToSpeaker]
    )
    try session.setPreferredSampleRate(sampleRate)
    try session.setPreferredIOBufferDuration(0.02)
    try session.setActive(true)
  }

  func startListening(sampleRate: Double) -> Bool {
    if isListening { return true }

    do {
      try configureAudioSession(sampleRate: sampleRate)

      let inputNode = engine.inputNode
      let inputFormat = inputNode.outputFormat(forBus: 0)
      guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
        onError("Geçersiz mikrofon formatı.")
        return false
      }

      guard let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: sampleRate,
        channels: 1,
        interleaved: true
      ) else {
        onError("48 kHz PCM16 hedef formatı oluşturulamadı.")
        return false
      }

      guard let audioConverter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
        onError("Ses dönüştürücü başlatılamadı.")
        return false
      }

      targetInt16Format = targetFormat
      converter = audioConverter

      inputNode.removeTap(onBus: 0)
      inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
        self?.processInputBuffer(buffer: buffer)
      }

      if !engine.isRunning {
        engine.prepare()
        try engine.start()
      }
      isListening = true
      return true
    } catch {
      onError("Mikrofon dinleme başlatılamadı: \(error.localizedDescription)")
      return false
    }
  }

  private func processInputBuffer(buffer: AVAudioPCMBuffer) {
    guard let audioConverter = converter, let outFormat = targetInt16Format else { return }

    let ratio = outFormat.sampleRate / buffer.format.sampleRate
    let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
    guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: outCapacity) else {
      return
    }

    var inputProvided = false
    var convError: NSError?
    let status = audioConverter.convert(to: outBuffer, error: &convError) { _, outStatus in
      if inputProvided {
        outStatus.pointee = .noDataNow
        return nil
      }
      inputProvided = true
      outStatus.pointee = .haveData
      return buffer
    }

    if status == .error || convError != nil {
      return
    }

    let frameLength = Int(outBuffer.frameLength)
    guard frameLength > 0, let int16Ptr = outBuffer.int16ChannelData?[0] else { return }
    let byteCount = frameLength * MemoryLayout<Int16>.size
    let chunk = Data(bytes: int16Ptr, count: byteCount)
    onPcmChunk(chunk)
  }

  func stopListening() {
    guard isListening else { return }
    isListening = false
    engine.inputNode.removeTap(onBus: 0)
    converter = nil
    targetInt16Format = nil
    if !playerNode.isPlaying && engine.isRunning {
      engine.stop()
    }
  }

  func playPcm(data: Data, sampleRate: Double, completion: @escaping (Error?) -> Void) {
    do {
      try configureAudioSession(sampleRate: sampleRate)

      let sampleCount = data.count / MemoryLayout<Int16>.size
      guard sampleCount > 0 else {
        DispatchQueue.main.async { completion(nil) }
        return
      }

      guard let floatFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: sampleRate,
        channels: 1,
        interleaved: false
      ),
      let pcmBuffer = AVAudioPCMBuffer(
        pcmFormat: floatFormat,
        frameCapacity: AVAudioFrameCount(sampleCount)
      ),
      let floatData = pcmBuffer.floatChannelData?[0] else {
        throw NSError(
          domain: "UltrasonicAudioEngine",
          code: -1,
          userInfo: [NSLocalizedDescriptionKey: "Ses tamponu oluşturulamadı."]
        )
      }

      pcmBuffer.frameLength = AVAudioFrameCount(sampleCount)
      data.withUnsafeBytes { rawBuf in
        let samples = rawBuf.bindMemory(to: Int16.self)
        for i in 0..<sampleCount {
          let s = Int16(littleEndian: samples[i])
          floatData[i] = Float(s) / 32768.0
        }
      }

      if !isPlayerAttached {
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: floatFormat)
        isPlayerAttached = true
      }

      if !engine.isRunning {
        engine.prepare()
        try engine.start()
      }

      playerNode.stop()

      var completed = false
      let finishOnce: () -> Void = {
        DispatchQueue.main.async {
          guard !completed else { return }
          completed = true
          completion(nil)
        }
      }

      playerNode.scheduleBuffer(
        pcmBuffer,
        at: nil,
        options: [],
        completionCallbackType: .dataPlayedBack
      ) { _ in
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
          finishOnce()
        }
      }
      playerNode.play()
    } catch {
      DispatchQueue.main.async { completion(error) }
    }
  }
}

private class DocumentPickerCoordinator: NSObject, UIDocumentPickerDelegate {
  private var completion: FlutterResult?

  func present(from viewController: UIViewController, completion: @escaping FlutterResult) {
    self.completion = completion

    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      #if canImport(UniformTypeIdentifiers)
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.item], asCopy: true)
      #else
      picker = UIDocumentPickerViewController(documentTypes: ["public.data"], in: .import)
      #endif
    } else {
      picker = UIDocumentPickerViewController(documentTypes: ["public.data"], in: .import)
    }

    picker.delegate = self
    picker.allowsMultipleSelection = false
    viewController.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    completion?(nil)
    completion = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let callback = completion else { return }
    completion = nil

    guard let url = urls.first else {
      callback(nil)
      return
    }

    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }

    do {
      let data = try Data(contentsOf: url)
      let payload: [String: Any] = [
        "name": url.lastPathComponent,
        "bytes": FlutterStandardTypedData(bytes: data)
      ]
      callback(payload)
    } catch {
      callback(FlutterError(code: "READ_ERROR", message: error.localizedDescription, details: nil))
    }
  }
}
