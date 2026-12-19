# API

- Existing clients keep working: no field removed or renamed without a new version or a transition period.
- Input is validated on the server; a bad request gets a clear 4xx with a message, never a 500.
- A test covers the success case and at least one error case of each changed endpoint.
- Every endpoint that needs a login checks it, and a caller only sees their own data.
- Slow or large answers are paginated or limited; timeouts and retries of outgoing calls are set.
- The API description (OpenAPI, GraphQL schema, docs) matches the code.
