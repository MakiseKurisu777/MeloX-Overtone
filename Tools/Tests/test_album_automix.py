"""Check the iOS queue's album transitions, including persistence and edits."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
QUEUE = ROOT / "MeloX/Core/Playback/Queue"

CHECKS = r"""
import Foundation

struct Song: Codable { let id: Int }
enum L10n { static func string(_ key: String) -> String { key } }

let album = (1...3).map(Song.init)
var queue = PlaybackQueue()
queue.replace(with: album, startingAt: 0)
precondition(!queue.preservesAlbumTransition)
queue.replace(with: album, startingAt: 0, isFullAlbum: true)
precondition(queue.preservesAlbumTransition)
queue.toggleShuffle()
precondition(!queue.preservesAlbumTransition)
queue.toggleShuffle()
precondition(queue.preservesAlbumTransition)
queue.append(Song(id: 4))
precondition(queue.preservesAlbumTransition)
precondition(queue.select(index: 2))
precondition(!queue.preservesAlbumTransition) // End of album to appended item.

let snapshot = PlaybackSnapshot(queue: queue.songs, currentIndex: 1, progress: 40,
    repeatMode: "off", isShuffled: false, shuffledOrder: [], albumTrackCount: queue.albumTrackCount,
    volume: 1, historySourceID: nil, heartModeEnabled: nil, autoplayEnabled: true,
    autoMixEnabled: true, queueModeIndicator: nil)
let data = try JSONEncoder().encode(snapshot)
let restored = try JSONDecoder().decode(PlaybackSnapshot.self, from: data)
queue.restore(songs: restored.queue, currentIndex: restored.currentIndex, isShuffled: restored.isShuffled,
              shuffledOrder: restored.shuffledOrder, albumTrackCount: restored.albumTrackCount ?? 0)
precondition(queue.preservesAlbumTransition && restored.autoMixEnabled == true)
var legacy = try JSONSerialization.jsonObject(with: data) as! [String: Any]
legacy.removeValue(forKey: "albumTrackCount")
let oldSnapshot = try JSONDecoder().decode(PlaybackSnapshot.self,
    from: JSONSerialization.data(withJSONObject: legacy))
precondition(oldSnapshot.albumTrackCount == nil && oldSnapshot.autoMixEnabled == true)

queue.replace(with: album, startingAt: 0, isFullAlbum: true)
queue.moveUpcomingSongs(fromOffsets: [0], toOffset: 1, wraps: false)
precondition(queue.preservesAlbumTransition) // No-op drag.
queue.moveUpcomingSongs(fromOffsets: [0], toOffset: 2, wraps: false)
precondition(!queue.preservesAlbumTransition)
queue.replace(with: album, startingAt: 0, isFullAlbum: true)
queue.remove(at: 1)
precondition(!queue.preservesAlbumTransition)
queue.replace(with: album, startingAt: 0, isFullAlbum: true)
queue.insertNext(Song(id: 5))
precondition(!queue.preservesAlbumTransition)
queue.replace(with: album, startingAt: 0)
precondition(!queue.preservesAlbumTransition)
"""


class AlbumAutoMixTests(unittest.TestCase):
    def test_album_transitions(self):
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text(CHECKS)
            binary = main.with_name("checks")
            subprocess.run(["swiftc", QUEUE / "PlaybackQueue.swift", QUEUE / "PlaybackPersistence.swift",
                            main, "-o", binary], check=True)
            subprocess.run([binary], check=True)
