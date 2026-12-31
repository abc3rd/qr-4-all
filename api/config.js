// Public runtime config for the admin page. Only publishable values leave
// the server: the Supabase URL and publishable (anon) key are public by
// design and only allow calling the RPC functions. No secret ever goes here.
// Switch databases by changing Vercel env, not code:
//   SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY
module.exports = (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  const url = process.env.SUPABASE_URL || '';
  const publishableKey = process.env.SUPABASE_PUBLISHABLE_KEY || '';
  res.statusCode = url && publishableKey ? 200 : 503;
  res.end(JSON.stringify({ supabaseUrl: url, publishableKey }));
};
