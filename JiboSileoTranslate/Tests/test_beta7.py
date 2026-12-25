#!/usr/bin/env python3
"""Static beta7 contracts; no device or live translation requests.

beta7 is free-only. These assertions exist to keep it that way:
  * exactly two providers, both key-less (Bing + MyMemory)
  * no Baidu / OpenAI-compatible endpoint, header or credential plumbing
  * the settings page ships no credential editors at all
"""
from pathlib import Path
import plistlib

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


tweak = read("Sources/Tweak.m")
engine = read("Engine/JBSTranslator.m")
header = read("Engine/JBSTranslator.h")
settings = read("Sources/JBSSettings.m")
settings_header = read("Sources/JBSSettings.h")
prefs = read("Prefs/Prefs.m")
root = plistlib.loads((ROOT / "Prefs/Resources/Root.plist").read_bytes())
build = read(".github/workflows/build.yml")
control = read("control")

# Provider set: exactly Bing + MyMemory, nothing keyed.
for name in ("JBSTranslationProviderMyMemory", "JBSTranslationProviderBing"):
    assert name in settings_header, name
for dead in ("JBSTranslationProviderBaidu", "JBSTranslationProviderOpenAICompatible",
             "JBSTranslationProviderGoogle", "JBSTranslationProviderLibreTranslateAstian"):
    for name, body in (("settings_header", settings_header), ("settings", settings),
                       ("engine", engine), ("tweak", tweak), ("prefs", prefs), ("header", header)):
        assert dead not in body, (dead, name)
for word in ("Baidu", "OpenAI", "fanyi-api.baidu.com", "api.deepseek.com", "Authorization", "Bearer"):
    assert word not in engine, word
    assert word not in tweak, word
    assert word not in prefs, word
    assert word not in settings, word
    assert word not in settings_header, word

# Only the two free endpoints, https only.
assert "https://api.mymemory.translated.net/get" in engine
assert "https://cn.bing.com/translator" in engine
assert "https://cn.bing.com/ttranslatev3" in engine
assert "http://" not in engine.lower()
assert "libretranslate" not in engine.lower()
assert "JBSFormEncode" in engine

# Bing needs a browser UA, a page token and one refetch on 205.
assert "JBSBingBrowserUA" in engine and "Version/16.5 Mobile" in engine
assert "params_AbusePreventionHelper" in engine
assert "code==205" in engine and "bingRetried" in engine
assert "JBSParseBingPage" in header and "JBSParseBingResponse" in header

# One request per chunk stays bounded, per provider.
assert "JBSProviderByteLimit" in engine and "JBSChunkAt" in engine
assert "case JBSTranslationProviderMyMemory: return 450;" in engine
assert "default: return 900;" in engine
assert "NSLog" not in engine and "NSLog" not in prefs
assert "consent.providers.v4" in tweak
assert "NSUserDefaults" in tweak and "Keychain" not in tweak

# Settings UI: three switches, zero credential editors.
switches = [row for row in root["items"] if row.get("cell") == "PSSwitchCell"]
assert len(switches) == 3, len(switches)
assert {row["key"] for row in switches} == {"Enabled", "ProviderBing", "ProviderMyMemory"}
assert not [row for row in root["items"] if row.get("cell") == "PSButtonCell"]
body = "\n".join(value for row in root["items"] for value in row.values() if isinstance(value, str))
for text in ("0.1.0-beta7", "必应", "MyMemory", "不需要账号", "不需要密钥"):
    assert text in body, text

# Version and build wiring.
assert "Version: 0.1.0-beta7" in control
assert "test_beta7.py" in build
assert "test_beta6.py" not in build and "test_beta5.py" not in build
assert "JiboSileoTranslate_0.1.0-beta7_source.zip" in build

print('{"beta7_static_contracts":true,"free_only":true,"device_tested":false,"live_network":false}')
