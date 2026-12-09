import AVFoundation
import Foundation
import NaturalLanguage
import Speech

enum VideoImportError: LocalizedError {
    case missingVideoTools, inaccessible, invalidSubtitle, noAudio, speechPermission, speechUnavailable, noDialogue, timedOut

    var errorDescription: String? {
        switch self {
        case .missingVideoTools:
            return "CaptureWord 内置的视频组件不完整，请重新安装应用。"
        case .inaccessible:
            return "无法读取这个视频。请检查网址，或补充剧集名和集数后重试。"
        case .invalidSubtitle:
            return "未读到可用字幕。请检查 SRT 或 VTT 文件。"
        case .noAudio:
            return "未读到可供转录的音轨。"
        case .speechPermission:
            return "请在系统设置的「隐私与安全性 → 语音识别」中授权 CaptureWord，再重新提取。"
        case .speechUnavailable:
            return "所选语言的本机语音识别不可用。请选择正确的对白语言后重试。"
        case .noDialogue:
            return "未识别到对白。请检查所选语言。"
        case .timedOut:
            return "提取超时。请稍后重试。"
        }
    }
}

enum VideoImporter {
    static let speechRevision = 1
    private struct Track: Decodable {
        let index: Int
        let codec_type: String
        let codec_name: String?
        let tags: [String: String]?
    }

    private struct Probe: Decodable {
        struct Format: Decodable {
            let tags: [String: String]?
            let duration: String?
        }
        let streams: [Track]
        let format: Format?
    }

    private struct PageMetadata: Decodable {
        struct Caption: Decodable { let url: URL?; let ext: String }
        let title: String?
        let series: String?
        let episode_number: Int?
        let season_number: Int?
        let duration: Double?
        let language: String?
        let subtitles: [String: [Caption]]?
        let automatic_captions: [String: [Caption]]?
    }

    private struct Cue {
        let start: Double
        let end: Double
        let text: String
        let speaker: String?
    }

    static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func importVideo(_ url: URL, input: InputLanguage, seriesHint: String = "", episodeHint: String = "",
                            progress: @MainActor @Sendable (String) -> Void) async throws -> VideoTranscript {
        let name = url.deletingPathExtension().lastPathComponent
        let fallbackTitle = name.isEmpty ? (url.host ?? "") : name.replacingOccurrences(of: "_", with: " ")
        let suffix = url.pathExtension.lowercased()
        if ["srt", "vtt"].contains(suffix) {
            return try fromSubtitle(await downloadCaption(url), fallbackTitle: fallbackTitle, input: input)
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CaptureWord-Video-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }

        var media = url
        var title = fallbackTitle
        var series = seriesHint
        var episode = episodeHint
        var spoken = input
        var pageDuration: Double?
        let location = episodeLocation(in: fallbackTitle)
        if series.isEmpty { series = location?.title ?? "" }
        if episode.isEmpty { episode = location?.label ?? "" }
        let direct = ["mp4", "m4v", "mov", "mkv", "webm", "m3u8", "mpd", "mp3", "m4a", "aac", "wav", "ogg", "flac", "ts"].contains(suffix)
        if !direct {
            let options = ["--ignore-config", "--no-plugin-dirs", "--no-cache-dir", "--no-playlist",
                           "--socket-timeout", "15", "--retries", "1"]
            let downloader: PageExtractor
            let info: PageMetadata
            do {
                downloader = try PageExtractor()
                let data = try await run(downloader.python, downloader.arguments + options +
                                         ["--skip-download", "--dump-single-json", "--", url.absoluteString],
                                         in: directory, timeout: 90)
                info = try JSONDecoder().decode(PageMetadata.self, from: data)
            } catch {
                try Task.checkCancellation()
                if series.isEmpty || episode.isEmpty,
                   let pageTitle = try await publicPageTitle(url), let location = episodeLocation(in: pageTitle) {
                    title = pageTitle
                    if series.isEmpty { series = location.title }
                    if episode.isEmpty { episode = location.label }
                }
                if let result = try await findOnline(title: title, series: series, episode: episode, input: spoken,
                                                     duration: nil, progress: progress) { return result }
                throw error
            }
            title = info.title ?? title
            let pageLocation = episodeLocation(in: title)
            if seriesHint.isEmpty { series = info.series ?? pageLocation?.title ?? series }
            if episodeHint.isEmpty {
                episode = info.episode_number.map { episodeLabel(info.season_number, $0) } ?? pageLocation?.label ?? episode
            }
            pageDuration = info.duration
            if spoken == .automatic { spoken = language(info.language) ?? .automatic }
            for tracks in [info.subtitles, info.automatic_captions].compactMap({ $0 }) {
                guard let (caption, captionLanguage) = selectCaption(tracks, preferred: spoken) else { continue }
                do {
                    let lines = try parseSubtitle(await downloadCaption(caption))
                    if !lines.isEmpty {
                        return VideoTranscript(title: title, series: series.isEmpty ? title : series, episode: episode,
                                               input: captionLanguage ?? input, lines: lines)
                    }
                } catch { try Task.checkCancellation() }
            }
            if let result = try await findOnline(title: title, series: series, episode: episode, input: spoken,
                                                 duration: pageDuration, progress: progress) { return result }
            let ffmpeg = try mediaTool("ffmpeg")
            await progress("未找到可用字幕，正在取得音频…")
            _ = try await run(downloader.python, downloader.arguments + options +
                              ["--ffmpeg-location", ffmpeg.deletingLastPathComponent().path,
                               "-f", "ba/b", "--no-simulate", "-o", "media.%(ext)s", "--", url.absoluteString],
                              in: directory, timeout: 900)
            guard let file = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .first(where: { $0.deletingPathExtension().lastPathComponent == "media" && $0.pathExtension != "part" }) else {
                throw VideoImportError.noAudio
            }
            media = file
        }

        let inputURL = media.isFileURL ? media.path : media.absoluteString
        let protocols = media.isFileURL ? "file" : "http,https,tcp,tls,crypto"
        let tlsOptions = media.scheme == "https" ? ["-tls_verify", "1"] : []
        let inputOptions = ["-protocol_whitelist", protocols] + tlsOptions
        let ffmpeg: URL
        let probe: Probe
        do {
            ffmpeg = try mediaTool("ffmpeg")
            let ffprobe = try mediaTool("ffprobe")
            let probeData = try await run(ffprobe, ["-v", "error"] + inputOptions +
                                          ["-show_entries", "format=duration:format_tags=title,show,episode_id,episode_sort,season_number:stream=index,codec_type,codec_name:stream_tags=language",
                                           "-of", "json", inputURL], in: directory, timeout: 60)
            probe = try JSONDecoder().decode(Probe.self, from: probeData)
        } catch {
            if direct, let result = try await findOnline(title: title, series: series, episode: episode, input: spoken,
                                                          duration: nil, progress: progress) { return result }
            throw error
        }
        let tags = probe.format?.tags ?? [:]
        title = tags["title"] ?? title
        let mediaLocation = episodeLocation(in: title)
        if seriesHint.isEmpty { series = tags["show"] ?? mediaLocation?.title ?? series }
        if episode.isEmpty {
            let season = tags["season_number"].flatMap(Int.init)
            episode = tags["episode_sort"].flatMap(Int.init).map { episodeLabel(season, $0) }
                ?? tags["episode_id"] ?? mediaLocation?.label ?? ""
        }

        let textCodecs = ["subrip", "webvtt", "mov_text", "text", "ass", "ssa", "ttml"]
        let textTracks = probe.streams.filter {
            $0.codec_type == "subtitle" && $0.codec_name.map(textCodecs.contains) == true
        }
        let preferred = textTracks.filter { language($0.tags?["language"]) == spoken }
        let unlabelled = textTracks.filter { language($0.tags?["language"]) == nil }
        let candidates = spoken == .automatic ? textTracks : preferred + unlabelled
        for track in candidates {
            do {
                let data = try await run(ffmpeg, ["-v", "error", "-nostdin"] + inputOptions +
                                         ["-i", inputURL, "-map", "0:\(track.index)", "-f", "webvtt", "pipe:1"],
                                         in: directory, timeout: 180)
                let lines = parseSubtitle(data)
                if !lines.isEmpty {
                    return VideoTranscript(title: title, series: series.isEmpty ? title : series, episode: episode,
                                           input: language(track.tags?["language"]) ?? spoken, lines: lines)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { continue }
        }

        let audioTracks = probe.streams.filter { $0.codec_type == "audio" }
        if direct {
            let original = spoken == .automatic ? (language(audioTracks.first?.tags?["language"]) ?? .automatic) : spoken
            if let result = try await findOnline(title: title, series: series, episode: episode, input: original,
                                                 duration: probe.format?.duration.flatMap(Double.init), progress: progress) {
                return result
            }
        }
        guard let audio = audioTracks.first(where: { language($0.tags?["language"]) == spoken }) ?? audioTracks.first else {
            throw VideoImportError.noAudio
        }
        if spoken == .automatic { spoken = language(audio.tags?["language"]) ?? .en }
        await progress("未找到可用字幕，正在准备本机转录…")
        let recognizer = try await speechRecognizer(for: spoken)
        let audioURL = directory.appendingPathComponent("audio.wav")
        _ = try await run(ffmpeg, ["-v", "error", "-nostdin"] + inputOptions +
                          ["-i", inputURL, "-map", "0:\(audio.index)", "-ac", "1", "-ar", "16000",
                           "-af", "highpass=f=90,dynaudnorm=f=250:g=7:p=0.90:m=8", "-c:a", "pcm_s16le",
                           audioURL.path],
                          in: directory, timeout: 900)
        let lines = try await transcribeAudio(audioURL, recognizer: recognizer, progress: progress)
        guard !lines.isEmpty else { throw VideoImportError.noDialogue }
        return VideoTranscript(title: title, series: series.isEmpty ? title : series, episode: episode,
                               input: spoken, lines: lines, source: "本机转录", speechRevision: speechRevision)
    }

    static func fromSubtitle(_ data: Data, fallbackTitle: String, input: InputLanguage) throws -> VideoTranscript {
        let lines = parseSubtitle(data)
        guard !lines.isEmpty else { throw VideoImportError.invalidSubtitle }
        return VideoTranscript(title: fallbackTitle, series: fallbackTitle, episode: "", input: input, lines: lines,
                               source: "字幕文件")
    }

    private struct EpisodeLocation {
        let title: String
        let season: Int?
        let number: Int
        var label: String { VideoImporter.episodeLabel(season, number) }
    }

    private static func episodeLabel(_ season: Int?, _ number: Int) -> String {
        season.map { String(format: "S%02dE%02d", $0, number) } ?? "第\(number)集"
    }

    private static func episodeLocation(in value: String) -> EpisodeLocation? {
        let patterns = [#"(?i)(?:^|[ ._\-])S(\d{1,3})[ ._\-]*E(\d{1,4})(?!\d)"#,
                        #"(?i)(?:^|[ ._\-])(\d{1,3})x(\d{1,4})(?!\d)"#,
                        #"第\s*(\d{1,3})\s*季[ ._\-]*第\s*(\d{1,4})\s*[集话話]"#,
                        #"第\s*(\d{1,4})\s*[集话話]"#,
                        #"^\s*(\d{1,4})\s*$"#]
        for pattern in patterns {
            guard let expression = try? NSRegularExpression(pattern: pattern),
                  let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let matchRange = Range(match.range, in: value),
                  let numberRange = Range(match.range(at: match.numberOfRanges - 1), in: value),
                  let number = Int(value[numberRange]), number > 0 else { continue }
            let season = match.numberOfRanges == 3
                ? Range(match.range(at: 1), in: value).flatMap { Int(value[$0]) } : nil
            guard value[matchRange.upperBound...].range(of: #"(?i)^\s*[-+&]\s*(?:E|S\d+E|\d+x)?\d"#,
                                                       options: .regularExpression) == nil else { return nil }
            let title = value[..<matchRange.lowerBound]
                .replacingOccurrences(of: "[._]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return EpisodeLocation(title: title, season: season, number: number)
        }
        return nil
    }

    private struct ShowResult: Decodable {
        struct Show: Decodable {
            struct Externals: Decodable { let imdb: String? }
            let id: Int
            let name: String
            let language: String?
            let externals: Externals?
        }
        let show: Show
    }

    private struct CatalogEpisode: Decodable {
        let season: Int
        let number: Int?
        let runtime: Double?
    }

    private struct SubtitleBundle: Decodable {
        struct Page: Decodable {
            struct File: Decodable {
                let language: String
                let format: String
                let duration_s: Double
                let release_name: String
                let download_url: URL
            }
            let items: [File]
        }
        let subtitles: Page
    }

    private final class SubtitleRedirects: NSObject, URLSessionTaskDelegate {
        static func allows(_ url: URL?) -> Bool {
            guard let url, url.scheme == "https", url.user == nil, url.password == nil, url.port == nil else { return false }
            return ["api.thesubtitledb.org", "files.thesubtitledb.org"].contains(url.host ?? "")
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(Self.allows(request.url) ? request : nil)
        }
    }

    private static func catalogData(_ address: String, query: [URLQueryItem] = [],
                                    session: URLSession = .shared) async throws -> Data {
        var parts = URLComponents(string: address)
        if !query.isEmpty { parts?.queryItems = query }
        guard let url = parts?.url else { throw VideoImportError.inaccessible }
        let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 12))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count <= 4 * 1024 * 1024 else { throw VideoImportError.inaccessible }
        return data
    }

    private static func publicPageTitle(_ url: URL) async throws -> String? {
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: URLRequest(url: url, timeoutInterval: 10))
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  http.mimeType == "text/html" else { return nil }
            var head = Data()
            for try await byte in bytes {
                head.append(byte)
                if head.count == 96 * 1024 || (byte == 62 && String(decoding: head.suffix(7), as: UTF8.self).lowercased() == "</head>") {
                    break
                }
            }
            let html = String(decoding: head, as: UTF8.self)
            let expression = try NSRegularExpression(pattern: #"(?is)<title\b[^>]*>([^<]{1,300})</title\s*>"#)
            guard let match = expression.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let title = Range(match.range(at: 1), in: html) else { return nil }
            return cleanSubtitle(String(html[title]))
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }

    private static func titleWithoutLeadingArticle(_ title: String) -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return title.hasPrefix("the ") ? String(title.dropFirst(4)) : title
    }

    private static func findOnline(title: String, series: String, episode: String, input: InputLanguage, duration: Double?,
                                   progress: @MainActor @Sendable (String) -> Void) async throws -> VideoTranscript? {
        try Task.checkCancellation()
        guard !series.isEmpty, series.count <= 100, let location = episodeLocation(in: episode) else { return nil }
        await progress("正在查找同一集的在线字幕…")
        do {
            let decoder = JSONDecoder()
            let results = try await catalogData("https://api.tvmaze.com/search/shows", query: [.init(name: "q", value: series)])
            let shows = try decoder.decode([ShowResult].self, from: results).map(\.show)
            let exact = shows.filter { $0.name.caseInsensitiveCompare(series) == .orderedSame }
            let matches = exact.isEmpty ? shows.filter {
                titleWithoutLeadingArticle($0.name) == titleWithoutLeadingArticle(series)
            } : exact
            guard matches.count == 1, let show = matches.first, let imdb = show.externals?.imdb,
                  imdb.range(of: #"^tt[0-9]+$"#, options: .regularExpression) != nil else { return nil }
            let preferred = input == .automatic ? (language(show.language) ?? .automatic) : input
            guard preferred != .automatic else { return nil }
            let data = try await catalogData("https://api.tvmaze.com/shows/\(show.id)/episodes")
            let episodes = try decoder.decode([CatalogEpisode].self, from: data)
            let matchingEpisodes = episodes.filter {
                $0.number == location.number && (location.season == nil || $0.season == location.season)
            }
            guard matchingEpisodes.count == 1, let match = matchingEpisodes.first else { return nil }
            let expectedDuration = duration ?? match.runtime.map { $0 * 60 }
            let query = [
                URLQueryItem(name: "lang", value: preferred == .zh ? "zh,ze,zt" : preferred.rawValue),
                URLQueryItem(name: "format", value: "srt"),
                URLQueryItem(name: "limit", value: "30")
            ]
            let session = URLSession(configuration: .ephemeral, delegate: SubtitleRedirects(), delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let response = try await catalogData(
                "https://api.thesubtitledb.org/v1/by-imdb/\(imdb)/season/\(match.season)/episode/\(location.number)",
                query: query, session: session)
            let bundle = try decoder.decode(SubtitleBundle.self, from: response)
            let candidates = bundle.subtitles.items.filter { file in
                guard file.format == "srt", language(file.language) == preferred,
                      SubtitleRedirects.allows(file.download_url),
                      file.release_name.range(of: #"(?i)E\d{1,4}\s*[-+&]\s*E?\d{1,4}|\d{1,3}x\d{1,4}\s*[-+&]\s*(?:\d{1,3}x)?\d{1,4}"#,
                                              options: .regularExpression) == nil else { return false }
                guard let expectedDuration, expectedDuration > 0 else { return true }
                return abs(expectedDuration - file.duration_s) <= max(45, expectedDuration * 0.22)
            }.sorted { a, b in
                guard let duration else { return a.release_name < b.release_name }
                return abs(duration - a.duration_s) < abs(duration - b.duration_s)
            }
            for file in candidates.prefix(3) {
                do {
                    var link = URLComponents(url: file.download_url, resolvingAgainstBaseURL: false)
                    let tracking = (link?.queryItems ?? []) + [URLQueryItem(name: "client", value: "CaptureWord")]
                    link?.queryItems = tracking
                    guard let address = link?.url?.absoluteString else { continue }
                    let caption = try await catalogData(address, session: session)
                    let lines = parseSubtitle(caption)
                    if !lines.isEmpty {
                        return VideoTranscript(title: title, series: show.name, episode: episodeLabel(match.season, location.number),
                                               input: preferred, lines: lines, source: "在线字幕")
                    }
                } catch { try Task.checkCancellation() }
            }
        } catch { try Task.checkCancellation() }
        return nil
    }

    private static func language(_ tag: String?) -> InputLanguage? {
        let code = tag?.lowercased().split(separator: "-").first
        switch code {
        case "en", "eng", "english": return .en
        case "ja", "jpn", "japanese": return .ja
        case "zh", "zho", "chi", "cmn", "yue", "ze", "zt", "chinese", "mandarin", "cantonese": return .zh
        default: return nil
        }
    }

    private static func selectCaption(_ tracks: [String: [PageMetadata.Caption]], preferred: InputLanguage)
        -> (URL, InputLanguage?)? {
        // The original automatic-caption track is preferred over its translated copies.
        let tags = tracks.keys.sorted {
            if $0.hasSuffix("-orig") != $1.hasSuffix("-orig") { return $0.hasSuffix("-orig") }
            return $0 < $1
        }
        for tag in tags {
            let actual = language(tag)
            guard preferred == .automatic || actual == preferred else { continue }
            for format in ["vtt", "srt"] {
                if let url = tracks[tag]?.first(where: { $0.ext == format })?.url,
                   webURL(url.absoluteString) != nil {
                    return (url, actual)
                }
            }
        }
        return nil
    }

    private static func downloadCaption(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 45))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count <= 16 * 1024 * 1024 else { throw VideoImportError.inaccessible }
        return data
    }

    private static func mediaTool(_ name: String) throws -> URL {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("VideoTools").appendingPathComponent(name),
              FileManager.default.isExecutableFile(atPath: url.path) else {
            throw VideoImportError.missingVideoTools
        }
        return url
    }

    private struct PageExtractor {
        let python: URL
        let arguments: [String]

        init() throws {
            guard let tools = Bundle.main.resourceURL?.appendingPathComponent("VideoTools") else {
                throw VideoImportError.missingVideoTools
            }
            python = tools.appendingPathComponent("python/bin/python3")
            let script = tools.appendingPathComponent("yt-dlp.pyz")
            let quickJS = tools.appendingPathComponent("qjs")
            let files = FileManager.default
            guard files.isExecutableFile(atPath: python.path), files.isReadableFile(atPath: script.path),
                  files.isExecutableFile(atPath: quickJS.path) else { throw VideoImportError.missingVideoTools }
            arguments = ["-I", "-B", script.path, "--no-js-runtimes", "--js-runtimes", "quickjs:\(quickJS.path)"]
        }
    }

    private static func run(_ executable: URL, _ args: [String], in directory: URL, timeout: TimeInterval) async throws -> Data {
        try Task.checkCancellation()
        let log = directory.appendingPathComponent("result-\(UUID())")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)
        defer {
            try? output.close()
            try? FileManager.default.removeItem(at: log)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        process.currentDirectoryURL = directory
        process.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while process.isRunning {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw VideoImportError.timedOut }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw VideoImportError.inaccessible }
        let size = try log.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 32 * 1024 * 1024 else { throw VideoImportError.inaccessible }
        return try Data(contentsOf: log)
    }

    private static func speechRecognizer(for language: InputLanguage) async throws -> SFSpeechRecognizer {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard status == .authorized else { throw VideoImportError.speechPermission }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.speechCode)),
              recognizer.supportsOnDeviceRecognition else { throw VideoImportError.speechUnavailable }
        return recognizer
    }

    private struct SpeechPiece {
        let start: Double
        let end: Double
        let text: String
    }

    private static func transcribeAudio(_ url: URL, recognizer: SFSpeechRecognizer,
                                        progress: @MainActor @Sendable (String) -> Void) async throws -> [VideoLine] {
        let audio = try AVAudioFile(forReading: url)
        let rate = audio.processingFormat.sampleRate
        let step = AVAudioFramePosition(rate * 10)
        let overlap = AVAudioFramePosition(rate * 1.25)
        let count = Int((audio.length + step - 1) / step)
        let chunk = url.deletingLastPathComponent().appendingPathComponent("speech.wav")
        var pieces: [SpeechPiece] = []
        for index in 0..<count {
            try Task.checkCancellation()
            await progress("正在本机转录音频（\(index + 1)/\(count)）…")
            let start = AVAudioFramePosition(index) * step
            let end = min(start + step, audio.length)
            let readStart = max(0, start - overlap)
            let readEnd = min(audio.length, end + overlap)
            let range = Double(start) / rate..<Double(end) / rate
            let result = try await recognizeWindow(audio, frames: readStart..<readEnd, chunk: chunk, recognizer: recognizer)
            let core = result.filter { range.contains(($0.start + $0.end) / 2) }
            // The recognizer can skip an earlier utterance when a window also contains the next speaker.
            let prefixEnd = min(core.first?.start ?? range.upperBound, range.lowerBound + 7)
            if prefixEnd - range.lowerBound >= 4 {
                let prefix = try await recognizeWindow(audio, frames: start..<AVAudioFramePosition(prefixEnd * rate),
                                                       chunk: chunk, recognizer: recognizer)
                pieces += prefix.filter { ($0.start + $0.end) / 2 < prefixEnd }
            }
            pieces += core
        }
        return speechLines(pieces)
    }

    private static func recognizeWindow(_ audio: AVAudioFile, frames: Range<AVAudioFramePosition>, chunk: URL,
                                        recognizer: SFSpeechRecognizer) async throws -> [SpeechPiece] {
        try Task.checkCancellation()
        let capacity = AVAudioFrameCount(frames.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: capacity) else {
            throw VideoImportError.noAudio
        }
        audio.framePosition = frames.lowerBound
        try audio.read(into: buffer, frameCount: capacity)
        try writeSpeechChunk(buffer, format: audio.fileFormat, to: chunk)
        do {
            return try await transcribe(chunk, at: Double(frames.lowerBound) / audio.processingFormat.sampleRate,
                                        recognizer: recognizer)
        } catch let error as NSError where error.domain == "kAFAssistantErrorDomain" && error.code == 1110 {
            return []
        }
    }

    private static func writeSpeechChunk(_ buffer: AVAudioPCMBuffer, format: AVAudioFormat, to url: URL) throws {
        let audio = try AVAudioFile(forWriting: url, settings: format.settings,
                                    commonFormat: buffer.format.commonFormat, interleaved: buffer.format.isInterleaved)
        try audio.write(from: buffer)
    }

    private static func speechLines(_ pieces: [SpeechPiece]) -> [VideoLine] {
        var groups: [[SpeechPiece]] = []
        var group: [SpeechPiece] = []
        for piece in pieces {
            if let previous = group.last, piece.start - previous.end > 1.1 {
                groups.append(group)
                group.removeAll(keepingCapacity: true)
            }
            group.append(piece)
        }
        if !group.isEmpty { groups.append(group) }
        return groups.flatMap { group in
            var text = ""
            var offsets: [(Int, Double)] = []
            for piece in group {
                if let left = text.last, let right = piece.text.first, left.isASCII, right.isASCII,
                   !left.isWhitespace, right.isLetter || right.isNumber {
                    text += " "
                }
                offsets.append((text.utf16.count, piece.start))
                text += piece.text
            }
            return sentences(in: text).map { line, range in
                let seconds = offsets.last(where: { $0.0 <= range.location })?.1 ?? group[0].start
                return VideoLine(seconds: seconds, text: line, speaker: nil)
            }
        }
    }

    private static func transcribe(_ url: URL, at start: Double, recognizer: SFSpeechRecognizer) async throws -> [SpeechPiece] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let results = AsyncThrowingStream<SFTranscription, Error> { continuation in
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    continuation.yield(result.bestTranscription)
                    continuation.finish()
                } else if let error {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return try await withThrowingTaskGroup(of: [SpeechPiece].self) { tasks in
            tasks.addTask {
                var iterator = results.makeAsyncIterator()
                guard let transcription = try await iterator.next() else { return [] }
                let text = transcription.formattedString as NSString
                let segments = transcription.segments
                return segments.enumerated().compactMap { index, segment in
                    let from = segment.substringRange.location
                    let to = index + 1 < segments.count ? segments[index + 1].substringRange.location : text.length
                    guard from < to, to <= text.length else { return nil }
                    return SpeechPiece(start: start + segment.timestamp, end: start + segment.timestamp + segment.duration,
                                       text: text.substring(with: NSRange(location: from, length: to - from)))
                }
            }
            tasks.addTask {
                try await Task.sleep(nanoseconds: 95_000_000_000)
                throw VideoImportError.timedOut
            }
            defer { tasks.cancelAll() }
            return try await tasks.next() ?? []
        }
    }

    private static func parseSubtitle(_ data: Data) -> [VideoLine] {
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { return [] }
        let source = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var cues: [Cue] = []
        for block in source.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[timeIndex].components(separatedBy: "-->")
            guard times.count == 2, let start = timestamp(times[0]), let end = timestamp(times[1]), end >= start else { continue }
            for (speaker, text) in spokenLines(Array(lines.dropFirst(timeIndex + 1))) {
                cues.append(Cue(start: start, end: end, text: text, speaker: speaker))
            }
        }

        var output: [VideoLine] = []
        var pending: Cue?
        var previous: Cue?
        func flush() {
            if let line = pending {
                output += sentences(in: line.text).map { VideoLine(seconds: line.start, text: $0.0, speaker: line.speaker) }
            }
            pending = nil
        }
        for cue in cues {
            if let old = previous, cue.speaker == old.speaker, cue.start <= old.end + 0.4,
               cue.text == old.text { continue }
            var text = cue.text
            // Roll-up captions can carry forward the preceding line or words.
            if let old = previous, cue.speaker == old.speaker, cue.start <= old.end + 0.2,
               text.hasPrefix(old.text + " ") {
                text = String(text.dropFirst(old.text.count + 1))
            }
            previous = cue
            if let line = pending, line.speaker == cue.speaker, cue.start <= line.end + 1.2,
               line.text.count + text.count <= 420,
               line.text.range(of: #"[.!?。！？][”’"」』)]*$"#, options: .regularExpression) == nil {
                pending = Cue(start: line.start, end: cue.end,
                              text: normalizedCapture(line.text + "\n" + text), speaker: line.speaker)
            } else {
                flush()
                pending = Cue(start: cue.start, end: cue.end, text: text, speaker: cue.speaker)
            }
        }
        flush()
        return output
    }

    private static func timestamp(_ raw: String) -> Double? {
        guard let stamp = raw.split(whereSeparator: \.isWhitespace).first else { return nil }
        let parts = stamp.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        let numbers = parts.compactMap { Double($0) }
        guard [2, 3].contains(parts.count), numbers.count == parts.count,
              numbers.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        return numbers.reduce(0) { $0 * 60 + $1 }
    }

    private static func spokenLines(_ lines: [String]) -> [(String?, String)] {
        var result: [(String?, String)] = []
        var speaker: String?
        var parts: [String] = []
        func flush() {
            let text = normalizedCapture(parts.joined(separator: "\n"))
            if !text.isEmpty { result.append((speaker, text)) }
            parts.removeAll()
        }
        for raw in lines {
            let voice = raw.range(of: #"(?i)<v(?:\.[^\s>]+)?\s+[^>]+>"#, options: .regularExpression)
            var text = cleanSubtitle(raw)
            if let voice {
                flush()
                let tag = raw[voice].dropFirst().dropLast()
                speaker = tag.firstIndex(where: \.isWhitespace).map { cleanSubtitle(String(tag[$0...])) }
            } else if let colon = text.firstIndex(where: { $0 == ":" || $0 == "：" }),
                      text[..<colon].range(of: #"^[\p{Lu}\p{Han}\p{Hiragana}\p{Katakana}][\p{L}\p{M}\p{N} .’'_-]{0,23}$"#,
                                           options: .regularExpression) != nil {
                flush()
                speaker = String(text[..<colon])
                text = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            } else if text.hasPrefix("- ") || text.hasPrefix("– ") {
                flush()
                speaker = nil
                text = String(text.dropFirst(2))
            }
            if !text.isEmpty { parts.append(text) }
        }
        flush()
        return result
    }

    private static func cleanSubtitle(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sentences(in text: String) -> [(String, NSRange)] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var output: [(String, NSRange)] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { output.append((sentence, NSRange(range, in: text))) }
            return true
        }
        return output
    }
}
