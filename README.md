# SnapOrthoBackend

> **Retired 2026-12-05.** This Vapor server no longer runs. Its routes were ported to
> Next.js on Vercel (`snaportho-web`, `/api/device/register`, `/api/notifications/*`,
> `/api/admin/notifications/*`, `/api/admin/push/test`, `/api/video-access`,
> `/api/brobot/avg-time`). nginx on the EC2 box forwards the old `api.snap-ortho.com`
> paths there so installed app builds keep working. The last deployed build was `9d124f3`.
> Unshipped notification-pilot work is on branch `wip/notification-pilot-2026-08`.

💧 A project built with the Vapor web framework.

## Getting Started

To build the project using the Swift Package Manager, run the following command in the terminal from the root of the project:
```bash
swift build
```

To run the project and start the server, use the following command:
```bash
swift run
```

To execute tests, use the following command:
```bash
swift test
```

### See more

- [Vapor Website](https://vapor.codes)
- [Vapor Documentation](https://docs.vapor.codes)
- [Vapor GitHub](https://github.com/vapor)
- [Vapor Community](https://github.com/vapor-community)
