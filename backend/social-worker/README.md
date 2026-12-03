# Focus Social Worker (Cloudflare Workers + Durable Objects + D1)

Single-writer `PodRoom` Durable Object backend powering Focus's ambient social Pods, live desks, Focus Together synced sprints, shared unbroken flames, Reward Mailbox events, and compressed 24h Day Ribbons.

## Local Development

```bash
cd backend/social-worker
npm install
npm test
npx wrangler dev
```

Point Focus (`Circle → Server`) at `http://127.0.0.1:8787` to test live WebSocket sync between Macs locally.

## Production Deploy

1. Create the D1 database and paste the returned `database_id` into `wrangler.toml`:
   ```bash
   npx wrangler d1 create focus-social
   npx wrangler d1 execute focus-social --remote --file=schema.sql
   ```
2. Set your session signing secret and disable dev header auth in `wrangler.toml` (`ALLOW_DEV_AUTH = "false"`):
   ```bash
   npx wrangler secret put AUTH_SECRET
   ```
3. Deploy:
   ```bash
   npx wrangler deploy
   ```
4. Paste the deployed `https://focus-social-worker.<account>.workers.dev` URL into `Circle → Server` on each Mac, create a Pod, and share the 6-character invite code.
