# SecretBox

A small local secret manager for macOS. Secrets are stored (encrypted) in the Keychain and can be collected automatically from your `.env` files. Native Swift app plus an optional Python CLI, no third-party dependencies.

## macOS app

```bash
sh build.sh
```

This builds `SecretBox.app`. Drag it into `Applications` and open it. You get a main window and a key icon in the menu bar; closing the window keeps the app running in the menu bar.

- Organize secrets into folders; search, add, edit, reveal, copy and delete them.
- **Choose Folder** to auto-save: its `.env` files are scanned every 10 seconds.
- Copied values are cleared from the clipboard after 30 seconds.
- **Open at Login** is in the menu bar menu (off by default).

Requires macOS 13 or later; the app talks to the Keychain directly and does not need Python. It is only ad-hoc signed, so macOS will block a copy built on another machine; build it on the machine where you use it. For the same reason macOS may ask you to allow Keychain access again after a rebuild.

## Command line

The CLI needs Python 3. It shares secret names with the app; because the two are separate programs, macOS may ask for permission when one reads a secret the other created.

```bash
python3 secretbox.py watch ~/code
```

This saves every variable in `.env`, `.env.local`, ... and saves again whenever a file changes. Keep the terminal open to keep watching, or add `--once` to scan a single time.

| Task | Command |
|---|---|
| Save by hand (input is hidden) | `python3 secretbox.py set myapp/API_KEY` |
| Read / copy | `python3 secretbox.py get myapp/API_KEY -c` |
| List names | `python3 secretbox.py list` |
| Delete | `python3 secretbox.py rm myapp/API_KEY` |
| Import a file | `python3 secretbox.py import path/.env -p myapp` |
| Run a command with secrets as environment variables | `python3 secretbox.py run myapp -- npm start` |

Secret names look like `folder/KEY`. With `watch`, the folder is the path relative to the watched directory, e.g. `code/shop/api`.

## Good to know

- `watch` saves **all** variables in `.env`, including harmless ones such as `PORT`.
- Removing a line from `.env` does not delete the stored secret. Use `rm` or the app.
- Your `.env` files stay in plain text on disk; SecretBox only keeps a copy in the Keychain.
- Other programs running under your user account can also read these secrets through the `security` command.
- `~/.secretbox/index.json` holds secret names, not values.
- Values are limited to 2500 bytes; multi-line `.env` values are not supported.

## License

[MIT](LICENSE)
