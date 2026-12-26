"""Synthetic fixtures only. No personal files or hardware-performance measurements."""
import json
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

import postcheck


def check():
    with TemporaryDirectory(prefix="pm140-") as temp:
        folder = Path(temp)
        first = folder / "合成 A.csv"
        first.write_text("Application,ProcessID,SwapChainAddress,MsBetweenPresents,MsPCLatency\n" +
                         "Fake.exe,7,a,5,NA\n" * 99 + "Fake.exe,7,a,25,9.5\n" +
                         "Fake.exe,7,a,0,NA\nFake.exe,7,b,8,NA\nFake.exe,8,a,12,NA\n" +
                         "Other.exe,9,c,6,NA\n", encoding="utf-8-sig")
        second = folder / "合成 B.csv"
        second.write_text("Application,FrameTime,FrameType\n" + "Fake.exe,4,Application\n" * 100)
        summary = json.loads(postcheck.tool(sys.executable, "-B", "-X", "utf8", str(Path(postcheck.__file__)),
                                            "frames", "--app", "fake.exe", str(first), str(second)).stdout)
        assert len(summary) == 4
        a, b, c, d = summary
        assert (a["valid"], a["skipped"], a["p99_ms"], a["max_ms"]) == (100, 1, 5, 25)
        assert a["avg_fps"] == round(100000 / 520, 3) and a["low_1pct_fps"] == 40
        assert a["MsPCLatency"]["n"] == 1 and a["MsPCLatency"]["p50_ms"] == 9.5
        assert b["low_1pct_fps"] is None and c["pid"] == "8" and d["avg_fps"] == 250
        assert "MsPCLatency" not in d
        second.write_text("Application,MsBetweenAppStart,FrameType\nFake.exe,4,x\nFake.exe,8,y\n")
        mixed, = postcheck.frame_rows(second)
        assert "avg_fps" not in mixed and "warning" in mixed
        second.write_text("Application,FrameTime\nFake.exe,NaN\nFake.exe,-1\nFake.exe,inf\n")
        invalid, = postcheck.frame_rows(second)
        assert invalid["valid"] == 0 and invalid["skipped"] == 3 and "avg_fps" not in invalid
        second.write_text("Application,MsCPUBusy,MsCPUWait\nFake.exe,4,0\nFake.exe,1,3\nFake.exe,2,-1\n")
        cpu, = postcheck.frame_rows(second)
        assert cpu["valid"] == 2 and cpu["skipped"] == 1 and cpu["avg_fps"] == 250 and cpu["mean_ms"] == 4
        print("PASS synthetic CSV only, no hardware performance measured")
        clip = folder / "合成双音轨.mkv"
        postcheck.tool("ffmpeg", "-nostdin", "-v", "error", "-n",
                       "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo:d=0.5",
                       "-f", "lavfi", "-i", "anoisesrc=r=48000:d=0.25:s=7",
                       "-map", "0:a", "-map", "1:a", "-c:a", "pcm_s16le", str(clip))
        before = clip.stat()
        silent, signal = postcheck.audio_rows(clip)
        assert silent["status"] == "全程数字静音" and silent["decoded_seconds"] == 0.5
        assert signal["status"] == "检测到非静音样本" and signal["decoded_seconds"] == 0.25
        assert silent["index"] == 0 and signal["index"] == 1
        assert before.st_mtime_ns == clip.stat().st_mtime_ns and before.st_size == clip.stat().st_size
        empty = folder / "无音轨.mp4"
        postcheck.tool("ffmpeg", "-nostdin", "-v", "error", "-n",
                       "-f", "lavfi", "-i", "color=s=32x32:d=0.1", "-an", "-c:v", "mpeg4", str(empty))
        no_tracks, = postcheck.audio_rows(empty)
        assert no_tracks["tracks"] == 0
        print("PASS synthetic audio only, silence, signal, duration, no tracks, no personal media")


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Run without -O to enable assertions")
    check()
