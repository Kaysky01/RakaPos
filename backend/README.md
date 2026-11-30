# RAKA POS Backend

REST API server for RAKA POS system built with Go, Gin, and PostgreSQL.

## Prerequisites

- Go 1.21+
- PostgreSQL 12+
- golang-migrate CLI

### Install golang-migrate

```bash
# Windows
choco install golang-migrate

# Or build from source
go install -tags 'postgres' github.com/golang-migrate/migrate/v4/cmd/migrate@latest
```

## Setup

1. **Clone and navigate to backend**

```bash
cd backend
```

2. **Create `.env` file** (copy from `.env.example`)

```bash
cp ..\.env.example .env
```

3. **Update `.env` with your database credentials**

```
DATABASE_URL=postgres://user:password@localhost:5432/raka_pos_dev
JWT_SECRET=your-super-secret-key
```

4. **Install dependencies**

```bash
go mod download
```

5. **Run migrations**

```bash
migrate -path db/migrations -database "$env:DATABASE_URL" up
```

**Note for Windows PowerShell:**
```powershell
$env:DATABASE_URL = "postgres://postgres:postgres@localhost:5432/raka_pos_dev"
migrate -path db/migrations -database $env:DATABASE_URL up
```

## Development

### Run server

```bash
go run cmd/server/main.go
```

Server starts at `http://localhost:8080`

### Health check

```bash
curl http://localhost:8080/health
```

### Run migrations (development)

```bash
# Up
migrate -path db/migrations -database "$env:DATABASE_URL" up

# Down (rollback all)
migrate -path db/migrations -database "$env:DATABASE_URL" down

# Specific version
migrate -path db/migrations -database "$env:DATABASE_URL" goto 2
```

## API Documentation

All endpoints except `/auth/login` require JWT token in `Authorization: Bearer <token>` header.

### Auth Endpoints

- `POST /api/v1/auth/login` - Login with username and password
- `GET /api/v1/auth/me` - Get current user info
- `GET /api/v1/auth/menus` - Get accessible menus

## Testing

### Test login

```bash
curl -X POST http://localhost:8080/api/v1/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username":"admin","password":"admin"}'
```

### Test protected endpoint

```bash
# Replace TOKEN with actual token from login
curl http://localhost:8080/api/v1/auth/me \
  -H "Authorization: Bearer TOKEN"
```

## Project Structure

```
backend/
├── cmd/server/          # Entry point
├── internal/
│   ├── auth/           # Authentication & JWT
│   ├── handler/        # HTTP handlers
│   ├── middleware/     # Middleware (auth, CORS)
│   ├── catalog/        # Catalog logic (WIP)
│   └── ...
├── db/
│   ├── migrations/     # SQL migrations
│   └── queries/        # sqlc queries (WIP)
├── pkg/                # Shared packages (WIP)
├── go.mod
├── go.sum
└── README.md
```

## Build for Production

```bash
go build -o raka-pos.exe cmd/server/main.go
```

Then run:
```bash
raka-pos.exe
```

## Troubleshooting

### Database connection refused
- Ensure PostgreSQL is running
- Check `DATABASE_URL` in `.env`

### Migrations failed
- Run `migrate -path db/migrations -database "$env:DATABASE_URL" version` to check current version
- Check migration files for SQL syntax errors

### Port already in use
- Change `PORT` in `.env`
- Or kill process: `Get-Process -Name "raka-pos" | Stop-Process`

## Next Steps

See project root `docs/ASUMSI.md` for business logic clarifications.
<!--  -->