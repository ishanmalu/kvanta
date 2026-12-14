import { send, route } from '../lib/http.js';
import { authed } from '../lib/auth.js';
import { mode, blobPath } from '../lib/storage.js';
export default route(async (req, res) => { const a = authed(req); send(res, 200, { authed: a, mode, prefix: a && mode === 'blob' ? blobPath('') : '' }); }, { auth: false });
