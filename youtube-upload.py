#!/usr/bin/env python3
"""
Upload dashcam footage to YouTube as private/unlisted videos.

Usage:
    python3 youtube-upload.py <file_path> [--playlist PLAYLIST_ID] [--privacy private|unlisted] [--event] [--title-prefix PREFIX]

Requires:
    pip install google-api-python-client google-auth-httplib2 google-auth-oauthlib
"""

import argparse
import os
import re
import sys
from datetime import datetime
from pathlib import Path

import google.auth.exceptions
import google.auth.transport.requests
from google.oauth2.credentials import Credentials
from google_auth_oauthlib.flow import InstalledAppFlow
from googleapiclient.discovery import build
from googleapiclient.errors import HttpError
from googleapiclient.http import MediaFileUpload

SCOPES = ["https://www.googleapis.com/auth/youtube.upload"]
TOKEN_FILE = os.environ.get(
    "YOUTUBE_TOKEN",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "youtube-token.json"),
)
CLIENT_SECRETS_FILE = os.environ.get(
    "YOUTUBE_CLIENT_SECRETS",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "client_secrets.json"),
)
CHUNK_SIZE = 50 * 1024 * 1024  # 50 MB


def authenticate():
    """Authenticate with YouTube API using OAuth2.

    First run opens the browser for consent. Subsequent runs reuse the
    saved token and refresh it automatically when expired.
    """
    creds = None

    if os.path.exists(TOKEN_FILE):
        creds = Credentials.from_authorized_user_file(TOKEN_FILE, SCOPES)

    if creds and creds.expired and creds.refresh_token:
        try:
            creds.refresh(google.auth.transport.requests.Request())
        except google.auth.exceptions.RefreshError:
            print("[auth] Token refresh failed — re-authenticating.", file=sys.stderr)
            creds = None

    if not creds or not creds.valid:
        if not os.path.exists(CLIENT_SECRETS_FILE):
            print(
                f"[error] Client secrets file not found: {CLIENT_SECRETS_FILE}",
                file=sys.stderr,
            )
            sys.exit(1)
        flow = InstalledAppFlow.from_client_secrets_file(CLIENT_SECRETS_FILE, SCOPES)
        creds = flow.run_local_server(port=0)

    # Persist token for future runs.
    with open(TOKEN_FILE, "w") as f:
        f.write(creds.to_json())

    return build("youtube", "v3", credentials=creds)


def parse_filename(filename: str, is_event: bool = False):
    """Parse an AzDome dashcam filename into structured metadata.

    Expected pattern: YYYY_MMDD_HHMMSS_2160F.mp4
    The trailing letter indicates the camera (F = Front, R = Rear).
    The number before it indicates resolution (2160 = 4K, 1080 = FHD).
    """
    stem = Path(filename).stem  # e.g. 2026_0220_221822_2160F

    pattern = r"^(\d{4})_(\d{4})_(\d{6})_(\d+)([A-Za-z])$"
    match = re.match(pattern, stem)
    if not match:
        return None

    year = match.group(1)
    mmdd = match.group(2)
    hhmmss = match.group(3)
    resolution = match.group(4)
    camera_code = match.group(5).upper()

    month = mmdd[:2]
    day = mmdd[2:]
    hour = hhmmss[:2]
    minute = hhmmss[2:4]
    second = hhmmss[4:]

    try:
        dt = datetime(int(year), int(month), int(day), int(hour), int(minute), int(second))
    except ValueError:
        return None

    camera_map = {"F": "Front", "R": "Rear", "I": "Interior"}
    camera_name = camera_map.get(camera_code, camera_code)

    resolution_map = {"2160": "4K 2160p", "1440": "2K 1440p", "1080": "FHD 1080p", "720": "HD 720p"}
    resolution_label = resolution_map.get(resolution, f"{resolution}p")

    return {
        "datetime": dt,
        "date_str": dt.strftime("%Y-%m-%d %H:%M:%S"),
        "camera": camera_name,
        "resolution": resolution_label,
        "is_event": is_event,
    }


def build_title(meta: dict, prefix: str | None = None) -> str:
    """Build a human-readable video title from parsed metadata."""
    event_tag = " EVENT" if meta["is_event"] else ""
    camera_part = f"({meta['camera']} {meta['resolution'].split()[0]})"
    title = f"Dashcam{event_tag} {meta['date_str']} {camera_part}"
    if prefix:
        title = f"{prefix} {title}"
    return title


def build_description(meta: dict, filename: str, file_size_bytes: int) -> str:
    """Build a descriptive body for the YouTube video."""
    size_mb = file_size_bytes / (1024 * 1024)
    if size_mb >= 1024:
        size_str = f"{size_mb / 1024:.1f} GB"
    else:
        size_str = f"{size_mb:.1f} MB"

    rec_type = "Event Recording" if meta["is_event"] else "Normal Recording"

    return (
        f"AzDome M17 Pro dashcam recording\n"
        f"Date: {meta['date_str']}\n"
        f"Camera: {meta['camera']} ({meta['resolution']})\n"
        f"Type: {rec_type}\n"
        f"File: {filename}\n"
        f"Size: {size_str}\n"
        f"\n"
        f"Auto-uploaded by AzDome Sync Daemon"
    )


def upload_video(youtube, file_path: str, title: str, description: str, privacy: str):
    """Upload a video to YouTube using resumable upload and return the video ID."""
    body = {
        "snippet": {
            "title": title,
            "description": description,
            "categoryId": "2",  # Autos & Vehicles
        },
        "status": {
            "privacyStatus": privacy,
        },
    }

    media = MediaFileUpload(file_path, chunksize=CHUNK_SIZE, resumable=True)
    request = youtube.videos().insert(part="snippet,status", body=body, media_body=media)

    response = None
    while response is None:
        try:
            status, response = request.next_chunk()
            if status:
                pct = int(status.progress() * 100)
                print(f"[upload] {pct}% complete", file=sys.stderr)
        except HttpError as e:
            print(f"[error] HTTP error during upload: {e}", file=sys.stderr)
            raise

    video_id = response["id"]
    print(f"[upload] Complete. Video ID: {video_id}", file=sys.stderr)
    return video_id


def add_to_playlist(youtube, video_id: str, playlist_id: str):
    """Add an uploaded video to a YouTube playlist."""
    body = {
        "snippet": {
            "playlistId": playlist_id,
            "resourceId": {
                "kind": "youtube#video",
                "videoId": video_id,
            },
        },
    }
    try:
        youtube.playlistItems().insert(part="snippet", body=body).execute()
        print(f"[playlist] Added to playlist {playlist_id}", file=sys.stderr)
    except HttpError as e:
        print(f"[error] Failed to add to playlist: {e}", file=sys.stderr)
        # Non-fatal — the video is already uploaded.


def main():
    parser = argparse.ArgumentParser(description="Upload dashcam footage to YouTube")
    parser.add_argument("file_path", nargs="?", help="Path to the video file")
    parser.add_argument("--playlist", help="YouTube playlist ID to add the video to")
    parser.add_argument(
        "--privacy",
        choices=["private", "unlisted"],
        default="private",
        help="Privacy status (default: private)",
    )
    parser.add_argument(
        "--event",
        action="store_true",
        help="Mark as event recording (e.g. collision detection triggered)",
    )
    parser.add_argument(
        "--title-prefix",
        help="Prefix to prepend to the title (e.g. car name)",
    )
    parser.add_argument(
        "--auth-only",
        action="store_true",
        help="Only run OAuth2 flow to generate token, then exit",
    )
    args = parser.parse_args()

    # Auth-only mode: just authenticate and exit
    if args.auth_only:
        print("[info] Running OAuth2 authentication flow...", file=sys.stderr)
        authenticate()
        print("[info] Authentication successful. Token saved.", file=sys.stderr)
        sys.exit(0)

    if not args.file_path:
        parser.error("file_path is required unless --auth-only is used")

    file_path = os.path.abspath(args.file_path)
    if not os.path.isfile(file_path):
        print(f"[error] File not found: {file_path}", file=sys.stderr)
        sys.exit(1)

    filename = os.path.basename(file_path)
    file_size = os.path.getsize(file_path)

    meta = parse_filename(filename, is_event=args.event)
    if meta is None:
        # Fallback for non-standard filenames.
        print(f"[warn] Could not parse filename pattern, using defaults.", file=sys.stderr)
        meta = {
            "datetime": datetime.now(),
            "date_str": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
            "camera": "Unknown",
            "resolution": "Unknown",
            "is_event": args.event,
        }

    title = build_title(meta, prefix=args.title_prefix)
    description = build_description(meta, filename, file_size)

    print(f"[info] File:    {filename}", file=sys.stderr)
    print(f"[info] Title:   {title}", file=sys.stderr)
    print(f"[info] Privacy: {args.privacy}", file=sys.stderr)

    try:
        youtube = authenticate()
        video_id = upload_video(youtube, file_path, title, description, args.privacy)

        if args.playlist:
            add_to_playlist(youtube, video_id, args.playlist)

        # Print video ID to stdout for capture by the daemon.
        print(video_id)
        sys.exit(0)

    except HttpError as e:
        print(f"[error] YouTube API error: {e}", file=sys.stderr)
        sys.exit(1)
    except Exception as e:
        print(f"[error] Unexpected error: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
