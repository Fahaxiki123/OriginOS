"""Read existing local PresentMon CSVs or recordings. No capture, configuration or installation."""
import argparse
import csv
import json
import math
import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path


CPU_SUM = "MsCPUBusy+MsCPUWait"
INTERVALS = ("MsBetweenPresents", "FrameTime", "MsBetweenAppStart", CPU_SUM)
LATENCIES = ("MsPCLatency", "MsClickToPhotonLatency", "MsAllInputToPhotonLatency",
             "ClickToPhotonLatency", "AllInputToPhotonLatency")
FORMATS = "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,mpegts,flv,wav"


def positive(value):
    try:
        number = float(value)
    except (ValueError, TypeError):
        return None
    return number if number > 0 and math.isfinite(number) else None


def percentile(ordered, p):
    return ordered[(len(ordered) * p + 99) // 100 - 1]


def frame_rows(path, app=None, metric=None):
    groups = defaultdict(lambda: {"times": [], "invalid": 0, "types": set(),
                                  "latency": defaultdict(list)})
    with path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream)
        headers = [s.strip() for s in (reader.fieldnames or [])]
        if len(set(headers)) != len(headers):
            raise ValueError("CSV 含重复列名")
        reader.fieldnames = headers
        candidates = [x for x in INTERVALS if set(x.split("+")).issubset(headers)]
        metric = metric or next(iter(candidates), None)
        if metric not in candidates or "Application" not in headers:
            raise ValueError("请提供含 Application 和帧间隔列的 PresentMon 原始逐帧 CSV")
        for row in reader:
            if None in row or None in row.values():
                raise ValueError(f"第 {reader.line_num} 行字段数不符")
            name = row["Application"].strip()
            if app and name.casefold() != app.casefold():
                continue
            key = name, row.get("ProcessID", "-"), row.get("SwapChainAddress", "-")
            data = groups[key]
            data["types"].add(row.get("FrameType", "-").strip())
            if metric == CPU_SUM:
                try:
                    busy, wait = float(row["MsCPUBusy"]), float(row["MsCPUWait"])
                    ms = positive(busy + wait) if busy >= 0 and wait >= 0 else None
                except ValueError:
                    ms = None
            else:
                ms = positive(row[metric])
            if ms is None:
                data["invalid"] += 1
                continue
            data["times"].append(ms)
            for field in LATENCIES:
                sample = positive(row.get(field))
                if sample is not None:
                    data["latency"][field].append(sample)
    if not groups:
        raise ValueError("没有匹配的进程或帧记录")
    for (name, pid, swap), data in groups.items():
        times = sorted(data["times"])
        n = len(times)
        result = dict(csv=path.name, app=name, pid=pid, swapchain=swap, metric=metric,
                      frame_types=sorted(data["types"]), valid=n, skipped=data["invalid"])
        if n == 0 or len(data["types"]) > 1:
            result["warning"] = "无有效数据" if not n else "存在多种帧类型，请关闭插帧后单独采集"
        else:
            slow = (n + 99) // 100
            mean_ms = math.fsum(times) / n
            result.update(avg_fps=round(1000 / mean_ms, 3), mean_ms=round(mean_ms, 6),
                          low_1pct_fps=round(1000 * slow / math.fsum(times[-slow:]), 3) if n >= 100 else None,
                          p50_ms=percentile(times, 50), p95_ms=percentile(times, 95),
                          p99_ms=percentile(times, 99), max_ms=times[-1])
            if n < 100:
                result["warning"] = "不足 100 个有效间隔，不计算 1% Low"
            for field, samples in data["latency"].items():
                samples.sort()
                result[field] = dict(n=len(samples), p50_ms=percentile(samples, 50),
                                     p95_ms=percentile(samples, 95))
        yield result


def tool(*args):
    return subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, check=True,
                          encoding="utf-8", errors="replace")


def audio_rows(path):
    source = ["-protocol_whitelist", "file", "-format_whitelist", FORMATS, "-i", str(path)]
    probe = tool("ffprobe", "-v", "error", "-select_streams", "a", "-of", "json",
                 "-show_entries", "stream=index,codec_name,sample_rate,channels", *source)
    streams = json.loads(probe.stdout)["streams"]
    if not streams:
        yield dict(file=path.name, tracks=0, status="没有音轨")
    for stream in streams:
        rate = int(stream["sample_rate"])
        if rate <= 0:
            raise ValueError("无法确认音轨采样率")
        scan = tool("ffmpeg", "-hide_banner", "-nostdin", "-nostats", "-xerror", *source,
                    "-map", f"0:{stream['index']}", "-vn", "-sn", "-dn", "-af",
                    "astats=reset=0:measure_perchannel=none:measure_overall=Peak_level+Number_of_samples+RMS_level",
                    "-f", "null", "-")
        stats = dict(re.findall(r"\[Parsed_astats[^\]]*\]\s+(Number of samples|Peak level dB|RMS level dB):\s*(\S+)",
                                scan.stderr))
        samples = int(stats.get("Number of samples", 0))
        result = dict(file=path.name, **stream)
        if samples <= 0:
            raise ValueError(f"音轨 {stream['index']} 未获取到有效样本，无法判定静音")
        peak, rms = float(stats["Peak level dB"]), float(stats["RMS level dB"])
        if any(not math.isfinite(v) and v != -math.inf for v in (peak, rms)):
            raise ValueError("音轨含无效采样值")
        result.update(decoded_seconds=round(samples / rate, 6),
                      peak_dbfs=peak if math.isfinite(peak) else "-inf",
                      rms_dbfs=rms if math.isfinite(rms) else "-inf",
                      status="全程数字静音" if peak == -math.inf else
                             "全程极低电平" if peak <= -60 else "检测到非静音样本")
        yield result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="action", required=True)
    frames = modes.add_parser("frames")
    frames.add_argument("--app", help="例 Game.exe")
    frames.add_argument("--metric", choices=INTERVALS)
    for cmd in (frames, modes.add_parser("audio")):
        cmd.add_argument("files", nargs="+", type=Path)
    args = parser.parse_args()
    rows = []
    try:
        for source in args.files:
            if str(source).startswith(("\\\\", "//")):
                raise ValueError("只接受本地文件")
            path = source.resolve(strict=True)
            if str(path).startswith("\\\\") or not path.is_file():
                raise ValueError("只接受本地文件")
            if args.action == "frames":
                rows.extend(frame_rows(path, args.app, args.metric))
            else:
                rows.extend(audio_rows(path))
    except (OSError, ValueError, KeyError, csv.Error, subprocess.CalledProcessError) as error:
        print(f"未完成 {source.name} 的检查，{error}", file=sys.stderr)
        return 1
    print(json.dumps(rows, ensure_ascii=False, indent=2, allow_nan=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
