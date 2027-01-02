import AVFoundation
import Foundation
import RhythMuseCore

// Reads tags and quality from an audio file. Cover bytes are handed back as they are.
public enum MetadataReader {
    public static func read(_ url: URL, id: String) async -> (track: Track, artwork: [Data]) {
        var track = Track(id: id, title: url.deletingPathExtension().lastPathComponent,
                          artist: "Artista desconocido", album: "Álbum desconocido",
                          duration: 0, added: Date())
        var artwork: [Data] = []
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration) { track.duration = d.seconds }
        for item in (try? await asset.load(.commonMetadata)) ?? [] {
            guard let key = item.commonKey else { continue }
            if key == .commonKeyArtwork {
                if let bytes = try? await item.load(.dataValue) { artwork.append(bytes) }
                continue
            }
            guard let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
            if key == .commonKeyTitle { track.title = value }
            if key == .commonKeyArtist { track.artist = value }
            if key == .commonKeyAlbumName { track.album = value }
        }
        let genreKeys: [AVMetadataIdentifier] = [.id3MetadataContentType, .iTunesMetadataUserGenre,
                                                 .quickTimeMetadataGenre]
        for item in (try? await asset.load(.metadata)) ?? [] {
            guard let identifier = item.identifier, genreKeys.contains(identifier),
                  let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
            track.genre = value
        }
        await readQuality(asset, into: &track)
        return (track, artwork)
    }

    private static func readQuality(_ asset: AVURLAsset, into track: inout Track) async {
        guard let audio = (try? await asset.loadTracks(withMediaType: .audio))?.first else { return }
        if let rate = try? await audio.load(.estimatedDataRate), rate > 0 {
            track.bitrate = Int((Double(rate) / 1000).rounded())
        }
        guard let description = (try? await audio.load(.formatDescriptions))?.first,
              let info = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return }
        if info.mSampleRate > 0 { track.sampleRate = info.mSampleRate }
        let ext = (track.id as NSString).pathExtension.lowercased()
        switch info.mFormatID {
        case kAudioFormatMPEGLayer3: track.codec = "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: track.codec = "AAC"
        case kAudioFormatFLAC: track.codec = "FLAC"
        case kAudioFormatAppleLossless: track.codec = "ALAC"
        case kAudioFormatLinearPCM:
            track.codec = ext == "wav" ? "WAV" : (ext == "aif" || ext == "aiff" ? "AIFF" : "PCM")
            if info.mBitsPerChannel > 0 { track.bitDepth = Int(info.mBitsPerChannel) }
        default: break
        }
        // En FLAC y ALAC la profundidad de bits viene indicada en las banderas.
        if info.mFormatID == kAudioFormatFLAC || info.mFormatID == kAudioFormatAppleLossless {
            let depths: [AudioFormatFlags: Int] = [1: 16, 2: 20, 3: 24, 4: 32]
            track.bitDepth = depths[info.mFormatFlags]
        }
    }
}
