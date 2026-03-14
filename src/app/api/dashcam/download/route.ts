import { type NextRequest, NextResponse } from "next/server";
import { NovatekClient } from "@/lib/dashcam";

const client = new NovatekClient();

/** Validate that the path looks like a legitimate dashcam file path. */
function isValidDashcamPath(path: string): boolean {
  // Reject path traversal
  if (path.includes("..")) return false;
  // Must start with expected dashcam mount prefix
  if (!path.startsWith("/mnt/tfcard/") && !path.startsWith("/DCIM/")) {
    return false;
  }
  return true;
}

export async function GET(request: NextRequest) {
  const { searchParams } = request.nextUrl;
  const filePath = searchParams.get("path");

  if (!filePath) {
    return NextResponse.json(
      { error: "Missing required query parameter: path" },
      { status: 400 },
    );
  }

  const normalizedPath = filePath.startsWith("/") ? filePath : `/${filePath}`;

  if (!isValidDashcamPath(normalizedPath)) {
    return NextResponse.json(
      { error: "Invalid file path" },
      { status: 400 },
    );
  }

  const url = client.downloadFileUrl(normalizedPath);

  try {
    const dashcamResponse = await fetch(url);

    if (!dashcamResponse.ok) {
      return NextResponse.json(
        { error: `Dashcam returned HTTP ${dashcamResponse.status}` },
        { status: 502 },
      );
    }

    const fileName = normalizedPath.split("/").pop() ?? "download";
    const contentLength = dashcamResponse.headers.get("content-length");
    const contentType =
      dashcamResponse.headers.get("content-type") ??
      "application/octet-stream";

    const headers = new Headers({
      "Content-Type": contentType,
      "Content-Disposition": `attachment; filename="${fileName}"`,
    });

    if (contentLength) {
      headers.set("Content-Length", contentLength);
    }

    // Stream the response body directly without buffering.
    return new Response(dashcamResponse.body, { headers });
  } catch (error) {
    const message =
      error instanceof Error ? error.message : "Failed to download file";
    return NextResponse.json({ error: message }, { status: 502 });
  }
}
