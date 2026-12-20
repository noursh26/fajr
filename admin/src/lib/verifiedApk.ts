export async function verifiedApk(
  release: { size_bytes: number; versioned_url: string; sha256: string },
  signal: AbortSignal,
  progress: (percent: number) => void,
) {
  const size = release.size_bytes;
  const bytes = new Uint8Array(size);
  const chunk = 1024 * 1024;
  let next = 0;
  let received = 0;

  async function worker() {
    while (next < size) {
      const start = next;
      next += chunk;
      const end = Math.min(start + chunk, size) - 1;
      const expected = `bytes ${start}-${end}/${size}`;
      for (let attempt = 0; ; attempt++) {
        signal.throwIfAborted();
        try {
          const response = await fetch(release.versioned_url, {
            headers: { Range: `bytes=${start}-${end}` },
            redirect: "error", cache: "no-store",
            signal: AbortSignal.any([signal, AbortSignal.timeout(60000)]),
          });
          if (response.status !== 206 || response.headers.get("Content-Range") !== expected) {
            await response.body?.cancel();
            throw new Error("Unexpected APK range");
          }
          const part = new Uint8Array(await response.arrayBuffer());
          if (part.length !== end - start + 1) throw new Error("Incomplete APK range");
          bytes.set(part, start);
          received += part.length;
          progress(Math.floor(received * 100 / size));
          break;
        } catch (error) {
          if (signal.aborted || attempt >= 3) throw error;
          await new Promise((resolve) => setTimeout(resolve, 500 * 2 ** attempt));
        }
      }
    }
  }

  await Promise.all([worker(), worker(), worker()]);
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  const hex = Array.from(hash, (b) => b.toString(16).padStart(2, "0")).join("");
  if (hex !== release.sha256.toLowerCase()) throw new Error("APK checksum mismatch");
  return new Blob([bytes], { type: "application/vnd.android.package-archive" });
}
