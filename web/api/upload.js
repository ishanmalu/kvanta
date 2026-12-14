// Direct browser → Blob uploads for big PDFs (prod only; bypasses the 4.5 MB function limit).
import { route, readJSON, send } from '../lib/http.js';
import { blobPath, mode } from '../lib/storage.js';

export default route(async (req, res) => {
  if (mode !== 'blob') return send(res, 400, { error: 'Direct upload needs Blob' });
  const { handleUpload } = await import('@vercel/blob/client');
  const body = await readJSON(req);
  const json = await handleUpload({
    body, request: req,
    onBeforeGenerateToken: async (pathname) => {
      if (!pathname.startsWith(blobPath('inbox/'))) throw new Error('Bad path');
      return { allowedContentTypes: ['application/pdf', 'image/png', 'image/jpeg', 'image/heic', 'image/webp'], maximumSizeInBytes: 200 * 1024 * 1024, addRandomSuffix: false };
    },
    onUploadCompleted: async () => {},
  });
  send(res, 200, { ...json, prefix: blobPath('') });
});
