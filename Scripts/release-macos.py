#!/usr/bin/env python3
"""Prepare locally signed Sparkle assets for a Finances GitHub release."""

import argparse
import base64
import hashlib
import os
from pathlib import Path
import plistlib
import re
import subprocess
import xml.etree.ElementTree as ET


PROJECT = Path(__file__).resolve().parent.parent
INFO_PLIST = PROJECT / "Resources/Info.plist"
APPLICATION_NAME = "Финансы.app"
ARCHIVE_NAME = "Finances-macOS.zip"
KEYCHAIN_ACCOUNT = "finances-updates"
SPARKLE_NAMESPACE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def run(*args, **kwargs):
    return subprocess.run([str(arg) for arg in args], cwd=PROJECT, check=True, **kwargs)


def read_plist(path):
    with path.open("rb") as source:
        return plistlib.load(source)


def sparkle_tools():
    artifacts = PROJECT / ".build/artifacts"
    tools = list(artifacts.glob("*/Sparkle/bin/generate_appcast"))
    if not tools:
        run("swift", "package", "--disable-sandbox", "resolve")
        tools = list(artifacts.glob("*/Sparkle/bin/generate_appcast"))
    if len(tools) != 1:
        raise ValueError("Не удалось найти единственный комплект инструментов Sparkle.")
    return tools[0].parent


def keychain_public_key(tools):
    key = run(tools / "generate_keys", "--account", KEYCHAIN_ACCOUNT, "-p",
              stdout=subprocess.PIPE, text=True).stdout.strip()
    if len(base64.b64decode(key, validate=True)) != 32:
        raise ValueError("Не удалось получить открытый ключ Sparkle.")
    return key


def setup():
    tools = sparkle_tools()
    public_key = read_plist(INFO_PLIST).get("SUPublicEDKey")
    if public_key:
        if keychain_public_key(tools) != public_key:
            raise ValueError("Ключ в Связке ключей не соответствует открытому ключу приложения.")
        print("Ключ обновлений в Связке ключей соответствует приложению.")
        return
    run(tools / "generate_keys", "--account", KEYCHAIN_ACCOUNT)
    run("plutil", "-insert", "SUPublicEDKey", "-string", keychain_public_key(tools), INFO_PLIST)


def verify_app(app, expected):
    if app.name != APPLICATION_NAME:
        raise ValueError(f"Для обновления нужен пакет с именем {APPLICATION_NAME}.")
    actual = read_plist(app / "Contents/Info.plist")
    keys = ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
            "SUPublicEDKey", "SUFeedURL", "SURequireSignedFeed",
            "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction",
            "SUAllowsPackageUpdates")
    if any(actual.get(key) != expected.get(key) for key in keys):
        raise ValueError("Метаданные собранного приложения отличаются от проекта.")
    sparkle = app / "Contents/Frameworks/Sparkle.framework/Versions/Current/Sparkle"
    if not sparkle.is_file():
        raise ValueError("В сборке отсутствует рабочий фреймворк Sparkle.")
    run("codesign", "--verify", "--deep", "--strict", "--all-architectures", app)
    for binary in (app / "Contents/MacOS" / actual["CFBundleExecutable"], sparkle):
        for architecture in ("arm64", "x86_64"):
            run("lipo", "-verify_arch", architecture, binary)


def verify_feed(feed, archive, expected, download_url, tools):
    channel = ET.parse(feed).getroot().find("channel")
    if channel is None or channel.findtext(f"{SPARKLE_NAMESPACE}bundleIdentifier") != expected["CFBundleIdentifier"]:
        raise ValueError("В ленте Sparkle указан неверный идентификатор приложения.")
    items = channel.findall("item")
    if len(items) != 1:
        raise ValueError("В ленте Sparkle ожидается один выпуск.")
    item = items[0]
    if (item.findtext(f"{SPARKLE_NAMESPACE}version") != expected["CFBundleVersion"]
            or item.findtext(f"{SPARKLE_NAMESPACE}shortVersionString") != expected["CFBundleShortVersionString"]):
        raise ValueError("Версия в ленте Sparkle не соответствует сборке.")
    enclosure = item.find("enclosure")
    if (enclosure is None or enclosure.get("url") != download_url
            or enclosure.get("length") != str(archive.stat().st_size)):
        raise ValueError("Лента Sparkle ссылается на другой архив.")
    signature = enclosure.get(f"{SPARKLE_NAMESPACE}edSignature")
    if not signature:
        raise ValueError("В ленте Sparkle отсутствует подпись архива.")
    run(tools / "sign_update", "--account", KEYCHAIN_ACCOUNT, "--verify", feed)
    run(tools / "sign_update", "--account", KEYCHAIN_ACCOUNT, "--verify", archive, signature)


def prepare(output, app):
    expected = read_plist(INFO_PLIST)
    repository = expected["FinancesUpdateRepository"]
    version = expected["CFBundleShortVersionString"]
    build = expected["CFBundleVersion"]
    if (not re.fullmatch(r"[A-Za-z0-9-]+/[A-Za-z0-9_.-]+", repository)
            or repository.rsplit("/", 1)[1] in {".", ".."}
            or not re.fullmatch(r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)", version)
            or not re.fullmatch(r"[1-9][0-9]*", build)):
        raise ValueError("Неверный адрес репозитория или номер версии выпуска.")
    prefix = f"https://github.com/{repository}/releases/"
    if expected.get("SUFeedURL") != prefix + "latest/download/appcast.xml":
        raise ValueError("Адрес ленты Sparkle не соответствует репозиторию выпуска.")
    if output.exists():
        raise ValueError("Укажите новый путь для артефактов выпуска.")
    tools = sparkle_tools()
    if keychain_public_key(tools) != expected.get("SUPublicEDKey"):
        raise ValueError("Ключ в Связке ключей не соответствует открытому ключу приложения.")

    if app is None:
        run("Scripts/build-app.sh", env={**os.environ, "FINANCES_BUILD_UNIVERSAL": "1"})
        app = PROJECT / APPLICATION_NAME
    verify_app(app, expected)

    output.mkdir(mode=0o700, parents=True)
    archive = output / ARCHIVE_NAME
    feed = output / "appcast.xml"
    download_prefix = f"{prefix}download/v{version}/"
    run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive)
    run(tools / "generate_appcast", "--download-url-prefix", download_prefix,
        "--maximum-deltas", "0", "--account", KEYCHAIN_ACCOUNT, output)
    verify_feed(feed, archive, expected, download_prefix + ARCHIVE_NAME, tools)
    digest = hashlib.sha256()
    with archive.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    (output / f"{ARCHIVE_NAME}.sha256").write_text(f"{digest.hexdigest()}  {ARCHIVE_NAME}\n")
    print(f"Подписанные файлы для релиза v{version}: {output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("setup", help="Настроить ключ Sparkle в Связке ключей")
    release = commands.add_parser("prepare", help="Собрать и подписать файлы выпуска")
    release.add_argument("output", type=Path)
    release.add_argument("--app", type=Path, help="Использовать уже проверенную универсальную сборку")
    args = parser.parse_args()
    try:
        if args.command == "setup":
            setup()
        else:
            prepare(args.output.expanduser().resolve(), args.app.expanduser().resolve() if args.app else None)
    except (KeyError, OSError, ValueError, ET.ParseError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
