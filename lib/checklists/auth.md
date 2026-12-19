# Login and permissions

- Every new or changed route checks who is signed in and what they may do, on the server, not only in the interface.
- A test shows that a user without the right gets 401 or 403, and one with it gets in.
- Passwords, tokens and session ids never reach a log, an error message, a URL or the browser's storage.
- Sessions and tokens expire, and signing out ends them on the server.
- Cookies are HttpOnly, Secure and SameSite; redirects after sign-in go only to your own addresses.
- Existing users stay signed in, or the pull request says why they have to sign in again.
