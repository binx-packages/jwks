# jwks

For [BinX](https://binx-lang.org) programs whose visitors sign in with Google, Auth0, Keycloak, Cognito or another service: it checks the tokens those services give. It fetches their public keys and keeps them fresh, and [jwt](https://github.com/binx-packages/jwt) does the checking. It also has the filter that protects your routes.

```sh
binx add github.com/binx-packages/jwks
binx allow jwks
```

`binx allow` lets the package use the network, to fetch the keys. That's why it isn't part of jwt: the package that holds your own secret keys reaches nothing.

Protect routes in three lines:

```binx
let auth = jwks.discover("https://accounts.google.com").audience("your-client-id")
let orders = http.routes().get("/orders", list_orders).around(auth.protect)
http.routes().group("", orders).serve(8080)
```

And in a route, the person who signed in, as your own type:

```binx
type Person {
  sub: String
  email: String = ""
}

fn list_orders(req: http.Request) -> http.Response! {
  let person: Person = jwks.user(req)
  http.text("the orders of {person.email}")
}
```

`examples/shop.bx` is a whole program. It runs with a pretend service, or with a real one.

## Contents

- [Which keys](#which-keys)
- [How the keys are kept](#how-the-keys-are-kept)
- [Settings](#settings)
- [Web requests](#web-requests)
- [Your own keys for others](#your-own-keys-for-others)
- [When it fails](#when-it-fails)
- [Compared with Go and Rust](#compared-with-go-and-rust)
- [Limits](#limits)
- [Tests](#tests)
- [License](#license)

## Which keys

| Function | What it gives |
|---|---|
| `discover(issuer)` | A guard, from the service's name alone. The service says where its keys are (OpenID Connect Discovery), and a token must be from it |
| `guard(url)` | A guard, from the address of the keys. Say the issuer yourself |
| `remote(url)` | The keys alone, for `jwt.guard(keys)` or `jwt.open(text, keys)` |

`discover_with`, `guard_with` and `remote_with` take [settings](#settings) too.

```binx
let auth = jwks.guard("https://www.googleapis.com/oauth2/v3/certs")
  .issuer("https://accounts.google.com")
  .audience("your-client-id")
```

A guard is jwt's, with [all its rules](https://github.com/binx-packages/jwt#checking-a-token): `audience`, `claim`, `scope`, `leeway`, `max_age`, `log`, `check` and the others. **Always say the audience.** Google signs tokens for every site with "Sign in with Google", and yours must only take the ones made for it. A guard without an audience refuses them.

Write the issuer letter for letter, as in its tokens:

| Service | Issuer |
|---|---|
| Google | `https://accounts.google.com` |
| Auth0 | `https://your-name.us.auth0.com/` (with the last `/`) |
| Keycloak | `https://your-server/realms/your-realm` |
| Cognito | `https://cognito-idp.ca-central-1.amazonaws.com/your-pool-id` |

Cognito's access tokens have no audience. Ask for the claim they have instead: `.claim("client_id", "your-client-id")`.

To check a token that isn't in a web request: `let person: Person = auth.read(token)`.

## How the keys are kept

Make the guard once, when the program starts. One process keeps the keys for the whole program:

- They're fetched at the first token. `auth.ready()` fetches them now, so a wrong address stops the program when it starts.
- They're kept as long as the server says, and then fetched again in the background. No visitor waits for that.
- A token with an unknown `kid` makes them be fetched again, but at most every 30 seconds. Made-up names can't make you flood the other server.
- When the server is down, the kept keys are used for one more day.
- Many requests at once make one fetch.
- `remote.close()` ends the process, for a program that makes many.

## Settings

```binx
let auth = jwks.guard_with("https://shop.example/keys", jwks.Fetch(timeout_ms: 3000, rsa: "PS256"))
```

| Setting | Default | What it is |
|---|---|---|
| `timeout_ms` | 10000 | The whole fetch ends in this time, redirects included |
| `max_size` | 524288 | The largest answer, in bytes |
| `max_keys` | 100 | The most keys in it |
| `keep_seconds` | 3600 | How long keys are kept when the server doesn't say (`Cache-Control: max-age`) |
| `least_seconds`, `most_seconds` | 300, 86400 | The limits of what the server may say |
| `stale_seconds` | 86400 | How much longer they're used while the server is down |
| `wait_seconds` | 30 | The least time between two fetches |
| `retry_seconds` | 5 | The same, after one that failed |
| `max_waiting` | 10000 | The most requests that wait for a fetch |
| `redirects` | 3 | How many are followed |
| `algorithms` | all but HMAC | The algorithms to take, as `[jwt.ES256]` |
| `rsa` | `jwt.RS256` | The algorithm of an RSA key that doesn't say its own |
| `ca_file` | `""` | A file with your own certificate authority |
| `allow_http` | `false` | `http://` is refused, except for this computer: whoever is on the way could give their own keys |

## Web requests

`auth.protect` goes around routes. It reads `Authorization: Bearer ...`, checks the token, and keeps it for the route. `import jwks` adds it to every guard, one with your own keys too (`jwt.guard(key)`).

| Function | What it does |
|---|---|
| `auth.protect` | For `.around(auth.protect)` |
| `auth.protect_with(take)` | The same, for a token that is somewhere else. `take` finds it in the request |
| `jwks.user(req)` | In a route: the claims, as your type |
| `jwks.token_of(req)` | In a route: the whole token |

With a cookie:

```binx
let app = http.routes()
  .get("/orders", list_orders)
  .around(auth.protect_with(fn(req) => req.cookie("session").text()))
```

What a visitor gets:

| Answer | When |
|---|---|
| 401 `sign in first` | No token, or one that isn't good. With `WWW-Authenticate` |
| 403 `you may not do this` | A good token without the scope |
| 503 `try again later` | The keys can't be had |

The reason goes to the guard's `log`: `.log(fn(e) { print(e.message) })`.

## Your own keys for others

When other programs check your tokens, they need your public keys. `page` is a route that gives them, and says how many seconds they may be kept:

```binx
let set = jwt.keys([jwt.es256(private_pem)?.named("2027")])
let app = http.routes().get("/.well-known/jwks.json", jwks.page(set, 3600))
```

The private halves never go out. A set of shared secrets is refused.

## When it fails

A token that isn't good fails as in [jwt](https://github.com/binx-packages/jwt#when-a-token-is-refused). Two failures come from here:

| Kind | `reason` | When |
|---|---|---|
| `Unavailable` | `keys` | The keys can't be had. The message says why: no answer, a 404, not JSON, too large |
| `Invalid` | `settings` | An address that isn't `https://`, or a setting that makes no sense |

## Compared with Go and Rust

| | jwks (BinX) | MicahParks/keyfunc and jwkset (Go) | jsonwebtoken (Rust) |
|---|---|---|---|
| Keys from an address, kept in memory | yes | yes | no, you fetch them |
| Fetched again in the background | yes | yes | no |
| Unknown `kid` fetches again, with a limit | yes | yes | no |
| Kept as long as the server says | yes | a fixed time | no |
| From the issuer's name (OpenID Connect) | yes | no | no |
| Filter for web routes | yes | no | no |
| Several addresses in one guard | no | yes | no |
| Keys kept in your own storage | `jwt.Keys` | yes | no |

## Limits

- One guard has one address. For two services, make two guards, and choose with `jwt.unverified(token).issuer`.
- The keys are in memory. Each program fetches its own.
- This package checks tokens. It doesn't send people to the service's sign-in page or trade codes for tokens (OAuth 2).
- Keys are for checking signatures. Keys for encryption in the set are left out.

## Tests

`./test.sh` runs 17 tests, and every line of the package runs (100%). The other server is written in the test, on 127.0.0.1: it gives new keys, takes old ones away, is slow, is down, sends elsewhere, and answers with wrong things. No test reaches the internet, so no real service was tried.

## License

[Apache License, Version 2.0](LICENSE). [CONTRIBUTING.md](CONTRIBUTING.md) says how to help.
