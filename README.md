# whispemacs

Transcribe an audio file with the [OpenAI Whisper](https://github.com/openai/whisper) command line tool and capture the text as a new Org TODO using `org-capture`.

`M-x whispemacs-transcribe` asks for an audio file and runs Whisper asynchronously in the background. When the transcription is ready, it is filed straight into your Org todo list according to `whispemacs-capture-template` — by default as a new TODO titled with the audio file name and an inactive time stamp, with the transcription as a single unwrapped paragraph in its body, without any prompt or capture buffer.

## Requirements

- Emacs 29.1 or newer
- Org mode 9.5 or newer (bundled with Emacs)
- The [Whisper](https://github.com/openai/whisper) command line tool, for example via `pip install -U openai-whisper` (Whisper also needs `ffmpeg` to read audio files)
- A working `org-capture` target (see `whispemacs-capture-template`)

## Installation

With [quelpa2](https://github.com/quelpa/quelpa2):

```elisp
(quelpa2 "https://github.com/steckerhalter/whispemacs")
```

With Emacs's built-in `package-vc`:

```elisp
(package-vc-install "https://github.com/steckerhalter/whispemacs")
```

Or clone the repository and add it to your `load-path`:

```elisp
(add-to-list 'load-path "~/code/whispemacs")
(require 'whispemacs)
```

## Usage

``` elisp
(whispemacs-transcribe)
```

or `M-x whispemacs-transcribe`. Pick an audio file and wait for the transcription process to finish. When the command is run from a dired buffer, the file at point is offered as the default answer to the prompt, so pressing `RET` transcribes it directly. The transcribed text is inserted at the `%i` placeholder of `whispemacs-capture-template`; the default template files the entry immediately, so make sure it is set to a target you actually use.

A convenient global key binding:

```elisp
(global-set-key (kbd "C-c w") #'whispemacs-transcribe)
```

The default capture template is:

```elisp
("W" "Whisper transcription" entry
 (file "todo.org")
 "* TODO %(file-name-nondirectory whispemacs-source-file) %U\n%i\n"
 :prepend t
 :immediate-finish t)
```

That prepends a new TODO to `todo.org` in `org-directory`, titled for example `audio.mp3 [2026-12-18 Fr 15:36]`, with the transcription below it. `%U` expands to an inactive Org time stamp, and `whispemacs-source-file` holds the absolute audio file name while the capture runs. `:immediate-finish t` files the entry without opening the capture buffer; remove it if you want to edit the entry before filing. The first element (`"W"`) is the `org-capture` template key. The template is added temporarily while capturing, so it takes precedence over an entry with the same key in `org-capture-templates`.

## Customization

| Variable | Default | Description |
| --- | --- | --- |
| `whispemacs-program` | `"whisper"` | Name or path of the Whisper executable. Set this to an absolute path if Emacs started from a desktop session cannot find `whisper` on its `exec-path`. |
| `whispemacs-model` | `"small"` | Whisper model name (`tiny`, `base`, `small`, `medium`, `large`, `turbo`, ...). Models are downloaded into the Whisper cache on first use. |
| `whispemacs-language` | `nil` | Language code such as `"en"` or `"de"`. `nil` lets Whisper detect the language. |
| `whispemacs-extra-args` | `nil` | Extra command line arguments, each as one string, e.g. `("--task" "translate")`. |
| `whispemacs-capture-template` | see above | The `org-capture` template entry used for the transcription. Must be an `entry` or `item` template containing `%i`. `:immediate-finish t` files the entry without interaction, and `whispemacs-source-file` holds the audio file name while capturing. |

Example configuration:

```elisp
(setq whispemacs-model "medium")
(setq whispemacs-capture-template
      '("W" "Whisper transcription" entry
        (file+headline "inbox.org" "Inbox")
        "* TODO %(file-name-nondirectory whispemacs-source-file) %U\n%i\n"
        :prepend t
        :immediate-finish t))
```

## How it works

1. `whispemacs-transcribe` prompts for an audio file with `read-file-name`.
2. It starts `whisper` as an asynchronous subprocess with `--output_format txt` and a temporary output directory.
3. When the process exits successfully, the generated `.txt` file is read, its content is trimmed, and its lines (Whisper writes one per segment) are joined into a single paragraph.
4. The text is passed to `org-capture-string` together with the template key from `whispemacs-capture-template`. The text fills the template's `%i` placeholder, and with the default template's `:immediate-finish t` the entry is filed without opening the capture buffer.

If Whisper fails, its output is kept in a `*whispemacs <filename>*` buffer and the exit status is reported in the echo area. If the transcript cannot be captured (for example because the template has no `%i`), the text is shown in the `*whispemacs transcription*` buffer so it is not lost.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
