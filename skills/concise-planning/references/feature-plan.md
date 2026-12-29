# Example: Concise Feature Plan

A worked example for an approved `SPEC.md` with five acceptance criteria. Names and paths are examples.

```markdown
# Plan

Add email and password sign-in to the API. Build registration first, because it proves that the route,
service, and database connect. Then add one behavior at a time, each with its test.

## Scope

- In: registration, login, token check on protected routes, admin-only access
- Out: social login, multi-factor authentication, password reset, user interface

## Action Items

[ ] [SEQ] 1. Add the `users` table migration and test database fixture in `migrations/` and `tests/conftest.py` (depends on: none)
[ ] [SEQ] 2. Add `POST /register` end to end: route, `UserService.register()`, hashed password, test - AC-001; check: `pytest tests/test_register.py` (depends on: 1)
[ ] [PAR] 3. Add a 409 response for a duplicate email in `UserService.register()` - AC-002; check: `pytest tests/test_register.py` (depends on: 2)
[ ] [PAR] 4. Add `POST /login` that returns a token, and 401 for a wrong password - AC-003; check: `pytest tests/test_login.py` (depends on: 2)
[ ] [SEQ] 5. Add a 401 response for a missing or expired token on `GET /me` in `src/auth/middleware.py` - AC-004; check: `pytest tests/test_me.py` (depends on: 4)
[ ] [SEQ] 6. Add a 403 response on `GET /admin/users` for a user without the admin role in `src/auth/roles.py` - AC-005; check: `pytest tests/test_admin.py` (depends on: 5)
[ ] [SEQ] 7. Verify with `pytest`, `ruff check`, and `ty check` (depends on: 3, 6)
[ ] [SEQ] 8. Verify the change in a security review, then commit (depends on: 7)

## Open Questions

- How long should a token stay valid? The plan assumes 30 minutes.
```

## Why This Split Works

- After step 2, a user can register. Each later step adds one behavior that can be tested on its own.
- No step is "create all models" or "write the tests". Each slice adds the code and test it needs.
- Steps 3 and 4 depend only on step 2 and mainly touch different code, so they may run at the same time.
- Security-sensitive work ends with a review step. The plan does not replace that gate.
