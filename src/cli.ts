#!/usr/bin/env node
import { join } from 'node:path'
import { danteHome, loadConfig } from './config.js'
import { runDoctor } from './doctor.js'
import { searchText } from './format.js'
import { launch } from './launch.js'
import { kodiApi } from './kodi.js'
import { serveMcp, VERSION } from './mcp.js'
import { lanAddress, makeAddonServer, PickRegistry } from './serve.js'
import { Dante } from './service.js'
import { findTitle } from './title.js'

const HELP = `dante ${VERSION}: Debrid Aggregator & Navigator Tracker Engine, an AI media concierge for Claude Code

  dante                    open Claude Code in your Dante folder, with Dante's tools and look
  dante setup              first-time setup: engines, debrid keys (stored in the Keychain), preferences
  dante doctor             check Claude Code, engines, debrid accounts, players and audio4films
  dante search TITLE [--season N --episode N] [--limit N]
                           search and rank without Claude
  dante serve [--port N]   serve the TV: the Kodi add-on browses and plays through this computer
                           (default port 7880; keep it running, e.g. as a launchd agent)
  dante remote-key         make a new key for the iPhone remote and copy it to the clipboard
                           (stored in the Keychain; the old key stops working)
  dante trakt              connect your Trakt: shows a code to approve on trakt.tv; the phone's shelves
                           then come from it, and the TV tells it what you watch
  dante trakt client       store your Trakt app's Client ID, copied to the clipboard (developer.trakt.tv)
  dante trakt status       say whether Trakt is connected, and as whom
  dante mcp                run the MCP server (Claude Code starts this itself)
  dante --version

Any other arguments go to Claude Code, e.g. \`dante --resume\`.
Folder: $DANTE_HOME, default ~/Dante.`

function flag(args: string[], name: string): string | undefined {
  const i = args.indexOf(name)
  return i >= 0 ? args[i + 1] : undefined
}

async function main(argv: string[]): Promise<number> {
  const [command, ...rest] = argv
  switch (command) {
    case '--version':
    case '-v':
      process.stdout.write(`dante ${VERSION}\n`)
      return 0
    case 'help':
    case '--help':
    case '-h':
      process.stdout.write(`${HELP}\n`)
      return 0
    case 'mcp':
      await serveMcp()
      return await new Promise<number>(() => {})
    case 'serve': {
      const dante = new Dante(loadConfig())
      // Not the MCP's Stremio port (play.port): a Claude session may hold that one.
      const port = Number(flag(rest, '--port') ?? 7880)
      const server = makeAddonServer(new PickRegistry(join(danteHome(), 'stremio.json')), kodiApi(dante))
      await new Promise<void>((resolve, reject) => {
        server.once('error', err =>
          reject((err as NodeJS.ErrnoException).code === 'EADDRINUSE' ? new Error(`port ${port} is in use: is Dante already serving? Try --port`) : err),
        )
        server.listen(port, '0.0.0.0', () => resolve())
      })
      process.stdout.write(`Dante is serving the TV at http://${lanAddress()}:${port}/kodi/ (Ctrl+C stops it)\n`)
      return await new Promise<number>(() => {})
    }
    case 'doctor':
      process.stdout.write(`${await runDoctor(new Dante(loadConfig()))}\n`)
      return 0
    case 'remote-key': {
      const [{ newRemoteKey }, { storeSecret }, { execFileSync }] = await Promise.all([
        import('./remote.js'),
        import('./secrets.js'),
        import('node:child_process'),
      ])
      const key = newRemoteKey()
      await storeSecret('dante.remote', key, 'Dante remote key')
      if (process.platform === 'darwin') {
        execFileSync('pbcopy', { input: key })
        process.stdout.write('New remote key stored in the Keychain and copied: paste it into the iPhone app (Universal Clipboard).\n')
      } else {
        process.stdout.write(`New remote key stored. Type it into the phone app:\n${key}\n`)
      }
      return 0
    }
    case 'trakt':
      return trakt(rest[0])
    case 'setup': {
      const { runSetup } = await import('./setup.js')
      return runSetup()
    }
    case 'search': {
      const positional = rest.filter((a, i) => !a.startsWith('--') && !rest[i - 1]?.startsWith('--'))
      const query = positional.join(' ')
      if (!query) {
        process.stderr.write('usage: dante search TITLE [--season N --episode N]\n')
        return 1
      }
      const season = flag(rest, '--season')
      const episode = flag(rest, '--episode')
      const [match] = await findTitle(query, season ? 'series' : undefined)
      if (!match) {
        process.stderr.write(`No title found for "${query}"\n`)
        return 1
      }
      const dante = new Dante(loadConfig())
      const result = await dante.search({
        imdbId: match.imdbId,
        type: match.type,
        title: match.name,
        year: match.year,
        season: season ? Number(season) : undefined,
        episode: episode ? Number(episode) : undefined,
      })
      process.stdout.write(`${searchText(result, Number(flag(rest, '--limit') ?? 8))}\n`)
      return 0
    }
    default:
      return launch(argv)
  }
}

async function trakt(sub: string | undefined): Promise<number> {
  if (sub === 'client') {
    const [{ storeSecret }, { execFileSync }] = await Promise.all([import('./secrets.js'), import('node:child_process')])
    const id = execFileSync('pbpaste', { encoding: 'utf8' }).trim()
    if (!/^[A-Za-z0-9_-]{20,128}$/.test(id)) {
      process.stderr.write('The clipboard does not hold a Trakt Client ID: copy it from your app on developer.trakt.tv and try again.\n')
      return 1
    }
    await storeSecret('dante.trakt-client', id, 'Dante Trakt Client ID')
    process.stdout.write('Trakt Client ID stored in the Keychain. Now run `dante trakt` to connect your account.\n')
    return 0
  }
  const client = await new Dante(loadConfig()).trakt()
  if (!client) {
    process.stderr.write('Dante needs your Trakt app first: copy its Client ID from developer.trakt.tv and run `dante trakt client`.\n')
    return 1
  }
  if (sub === 'status') {
    process.stdout.write((await client.connected()) ? `Trakt is connected as ${await client.user()}.\n` : 'Trakt is not connected: run `dante trakt`.\n')
    return 0
  }
  const code = await client.startLogin()
  process.stdout.write(`Open ${code.verificationUrl} and enter the code ${code.userCode} (it lasts ${Math.round(code.expiresIn / 60)} minutes). Waiting…\n`)
  await client.finishLogin(code)
  process.stdout.write(`Connected to Trakt as ${await client.user()}. The phone's shelves now come from your Trakt.\n`)
  return 0
}

main(process.argv.slice(2)).then(
  code => process.exit(code),
  err => {
    process.stderr.write(`dante: ${(err as Error).message}\n`)
    process.exit(1)
  },
)
