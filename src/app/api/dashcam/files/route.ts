import { type NextRequest, NextResponse } from "next/server";
import { NovatekClient } from "@/lib/dashcam";

const client = new NovatekClient();

export async function GET(request: NextRequest) {
  try {
    const { searchParams } = request.nextUrl;
    const folder = searchParams.get("folder");

    const allFiles = await client.getFileList();

    const files = folder
      ? allFiles.filter((file) => file.folder === folder)
      : allFiles;

    return NextResponse.json({ files });
  } catch (error) {
    const message =
      error instanceof Error ? error.message : "Failed to retrieve file list";
    return NextResponse.json({ error: message }, { status: 502 });
  }
}
