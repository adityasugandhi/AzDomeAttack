import { type NextRequest, NextResponse } from "next/server";
import { NovatekClient } from "@/lib/dashcam";

const client = new NovatekClient();

export async function GET(request: NextRequest) {
  const { searchParams } = request.nextUrl;
  const filePath = searchParams.get("path");

  if (!filePath) {
    return NextResponse.json(
      { error: "Missing required query parameter: path" },
      { status: 400 },
    );
  }

  // Reject path traversal and unexpected paths
  if (
    filePath.includes("..") ||
    (!filePath.startsWith("/mnt/tfcard/") && !filePath.startsWith("/DCIM/"))
  ) {
    return NextResponse.json(
      { error: "Invalid file path" },
      { status: 400 },
    );
  }

  try {
    const thumbnailUrl = client.getThumbnailUrl(filePath);
    const dashcamResponse = await fetch(thumbnailUrl);

    if (!dashcamResponse.ok) {
      return NextResponse.json(
        { error: `Dashcam returned HTTP ${dashcamResponse.status}` },
        { status: 502 },
      );
    }

    const contentType =
      dashcamResponse.headers.get("content-type") ?? "image/jpeg";
    const contentLength = dashcamResponse.headers.get("content-length");

    const headers = new Headers({
      "Content-Type": contentType,
      "Cache-Control": "public, max-age=3600",
    });

    if (contentLength) {
      headers.set("Content-Length", contentLength);
    }

    return new Response(dashcamResponse.body, { headers });
  } catch (error) {
    const message =
      error instanceof Error ? error.message : "Failed to fetch thumbnail";
    return NextResponse.json({ error: message }, { status: 502 });
  }
}
