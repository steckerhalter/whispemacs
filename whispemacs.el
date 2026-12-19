;;; whispemacs.el --- Transcribe audio with Whisper and capture it as an Org TODO -*- lexical-binding: t; -*-

;; Copyright 2026, Reto Hubmann

;; Author: Reto Hubmann (steckerhalter)
;; Version: 0.2
;; URL: https://github.com/steckerhalter/whispemacs
;; Package-Origin: (whispemacs :url "https://github.com/steckerhalter/whispemacs")
;; Package-Requires: ((emacs "29.1") (org "9.5"))
;; Keywords: audio, speech, transcription, org, capture

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program; if not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; `whispemacs' transcribes an audio file with the OpenAI Whisper
;; command line tool [1] and captures the resulting text as a new Org
;; TODO entry with `org-capture'.
;;
;; Call `whispemacs-transcribe', pick an audio file, and wait.  The
;; transcription runs asynchronously in a subprocess, so Emacs stays
;; responsive.  When Whisper finishes, the text is filed immediately
;; into the target of `whispemacs-capture-template' via `org-capture'.
;; The default template creates a TODO named after the audio file with
;; an inactive time stamp, and puts the transcription in its body as a
;; single paragraph; the lines Whisper emits per segment are joined.  Add
;; `:immediate-finish t' to a custom template to file it without
;; interaction, or remove it from the default template to open the
;; capture buffer for editing.
;;
;; The `whisper' executable must be installed and available on
;; `exec-path' (see `whispemacs-program'), and `org-capture' must be
;; configured with a target that the capture template can write to.
;;
;; [1] https://github.com/openai/whisper

;;; Code:

(require 'org-capture)
(require 'subr-x)

(declare-function dired-get-filename "dired"
                  (&optional localp no-error-if-not-filep))

(defgroup whispemacs nil
  "Transcribe audio with Whisper and capture it as an Org TODO."
  :prefix "whispemacs-"
  :group 'org)

(defcustom whispemacs-program "whisper"
  "Name or path of the Whisper command line executable.
The OpenAI Whisper command line tool is installed as `whisper' by
`pip install'."
  :type 'string)

(defcustom whispemacs-model "small"
  "Whisper model to use for transcription.
Common choices are \"tiny\", \"base\", \"small\", \"medium\", \"large\"
and \"turbo\".  Models are downloaded into the Whisper cache the first
time they are used."
  :type '(choice (const "tiny")
                 (const "base")
                 (const "small")
                 (const "medium")
                 (const "large")
                 (const "turbo")
                 (string :tag "Other")))

(defcustom whispemacs-language nil
  "Language of the audio, as a language code like \"en\" or \"de\".
When nil, Whisper detects the language automatically."
  :type '(choice (const :tag "Detect automatically" nil)
                 (string :tag "Language code")))

(defcustom whispemacs-extra-args nil
  "Extra arguments passed to the Whisper command line tool.
Each element is a separate argument, for example `(\"--task\"
\"translate\")' or `(\"--device\" \"cuda\")'."
  :type '(repeat string))

(defcustom whispemacs-capture-template
  '("W" "Whisper transcription" entry
    (file "todo.org")
    "* TODO %(file-name-nondirectory whispemacs-source-file) %U\n%i\n"
    :prepend t
    :immediate-finish t)
  "Org capture template used for transcriptions.
The first element is the template key, which is looked up
temporarily in `org-capture-templates' while capturing; a template
with the same key in `org-capture-templates' is shadowed.

The entry template must contain the \"%i\" placeholder, which is
replaced with the transcribed text.  The default template creates a
TODO titled with the audio file name and an inactive time stamp, with
the transcription as its body, and files it immediately because of
`:immediate-finish'.  Remove that property to open the capture buffer
for editing before filing.  The target file is resolved by
`org-capture', so relative file names are relative to `org-directory'."
  :type 'sexp)

(defvar whispemacs--last-directory nil
  "Directory of the last file transcribed in this session.")

(defvar whispemacs-source-file nil
  "Absolute name of the audio file currently being captured.
This is bound while a transcription is captured, so capture templates
can refer to it, for example with
`%(file-name-nondirectory whispemacs-source-file)'.")

(defun whispemacs--dired-file-at-point ()
  "Return the file at point in a dired buffer, or nil.
Directories are ignored."
  (when (derived-mode-p 'dired-mode)
    (let ((file (ignore-errors (dired-get-filename nil t))))
      (and file (not (file-directory-p file)) file))))

(defun whispemacs--read-file ()
  "Prompt for an audio file and return its absolute file name.
In a dired buffer, offer the file at point as the default."
  (let* ((at-point (whispemacs--dired-file-at-point))
         (file (read-file-name "Audio file to transcribe: "
                               (or (and at-point
                                        (file-name-directory at-point))
                                   whispemacs--last-directory
                                   default-directory)
                               at-point
                               t)))
    (unless (and (stringp file) (not (string-empty-p file)))
      (user-error "No file selected"))
    (setq file (expand-file-name file))
    (cond
     ((file-directory-p file)
      (user-error "Not an audio file: %s" file))
     ((not (file-readable-p file))
      (user-error "Audio file is not readable: %s" file)))
    (setq whispemacs--last-directory (file-name-directory file))
    file))

;;;###autoload
(defun whispemacs-transcribe (file)
  "Transcribe audio FILE with Whisper and capture the text as an Org TODO.
Interactively, prompt for FILE; in a dired buffer the file at point is
offered as the default.  The transcription runs asynchronously.  When
Whisper finishes, `org-capture' files an entry using
`whispemacs-capture-template'.  The default template files it
immediately, without opening a capture buffer; remove
`:immediate-finish' from the template to edit the entry before filing.
The transcribed text, with its lines joined into one paragraph, is
inserted at the template's \"%i\" placeholder."
  (interactive (list (whispemacs--read-file)))
  (setq file (expand-file-name file))
  (cond
   ((file-directory-p file)
    (user-error "Not an audio file: %s" file))
   ((not (file-readable-p file))
    (user-error "Audio file is not readable: %s" file))
   ((not (executable-find whispemacs-program))
    (user-error "Whisper executable not found: %s (customize `whispemacs-program')"
                whispemacs-program)))
  (whispemacs--transcribe file))

(defun whispemacs--transcribe (file)
  "Start Whisper to transcribe FILE and return the process."
  (let* ((output-dir (make-temp-file "whispemacs-" t))
         (output-file (expand-file-name
                       (concat (file-name-base file) ".txt")
                       output-dir))
         (buffer (generate-new-buffer " *whispemacs*"))
         (origin (current-buffer))
         (command (append
                   (list whispemacs-program
                         "--model" whispemacs-model
                         "--output_format" "txt"
                         "--output_dir" output-dir
                         "--verbose" "False")
                   (when whispemacs-language
                     (list "--language" whispemacs-language))
                   whispemacs-extra-args
                   (list file))))
    (message "Transcribing %s..." (file-name-nondirectory file))
    (let ((process (make-process
                    :name "whispemacs"
                    :buffer buffer
                    :command command
                    :coding 'utf-8
                    :connection-type 'pipe
                    :noquery t
                    :sentinel #'whispemacs--sentinel)))
      (process-put process 'whispemacs-buffer buffer)
      (process-put process 'whispemacs-origin origin)
      (process-put process 'whispemacs-output-dir output-dir)
      (process-put process 'whispemacs-output-file output-file)
      (process-put process 'whispemacs-file file)
      process)))

(defun whispemacs--sentinel (process _event)
  "Handle Whisper PROCESS finishing."
  (when (memq (process-status process) '(exit signal))
    (let* ((buffer (process-get process 'whispemacs-buffer))
           (origin (process-get process 'whispemacs-origin))
           (output-dir (process-get process 'whispemacs-output-dir))
           (output-file (process-get process 'whispemacs-output-file))
           (file (process-get process 'whispemacs-file))
           (ok (and (eq (process-status process) 'exit)
                    (zerop (process-exit-status process)))))
      (unwind-protect
          (if ok
              (progn
                (whispemacs--discard-buffer buffer)
                (whispemacs--finish origin file output-file))
            (whispemacs--fail buffer file process))
        (when (file-directory-p output-dir)
          (delete-directory output-dir t))))))

(defun whispemacs--discard-buffer (buffer)
  "Kill process output BUFFER when it is still alive."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (set-buffer-modified-p nil))
    (kill-buffer buffer)))

(defun whispemacs--join-lines (text)
  "Join the lines of TEXT into a single paragraph.
Whisper's TXT output has one line per segment; joining those lines
with spaces turns the transcription into one paragraph."
  (string-join (split-string text "[ \t]*[\r\n]+[ \t]*" t) " "))

(defun whispemacs--finish (origin file output-file)
  "Capture the transcript from OUTPUT-FILE for FILE.
ORIGIN is the buffer in which transcription was started."
  (let ((text (and (file-readable-p output-file)
                   (with-temp-buffer
                     (insert-file-contents output-file)
                     (whispemacs--join-lines
                      (string-trim (buffer-string)))))))
    (cond
     ((not (stringp text))
      (message "Whisper produced no output for %s"
               (file-name-nondirectory file)))
     ((string-empty-p text)
      (message "Whisper transcribed no speech from %s"
               (file-name-nondirectory file)))
     (t
      (let ((whispemacs-source-file file))
        (whispemacs--capture text origin))))))

(defun whispemacs--template-accepts-initial-p (template)
  "Return non-nil when capture TEMPLATE has an entry body with \"%i\"."
  (let ((type (nth 2 template))
        (body (nth 4 template)))
    (and (memq type '(entry item))
         (stringp body)
         (string-match-p "%i" body))))

(defun whispemacs--capture (text origin)
  "Start `org-capture' for TEXT, using ORIGIN as the source buffer."
  (let* ((template whispemacs-capture-template)
         (key (and (consp template) (car template)))
         (org-capture-templates (cons template org-capture-templates)))
    (if (not (and (stringp key)
                  (whispemacs--template-accepts-initial-p template)))
        (whispemacs--show-text
         text
         "the capture template must be an entry with a \"%i\" placeholder")
      (condition-case err
          (with-current-buffer (if (buffer-live-p origin)
                                   origin
                                 (current-buffer))
            (org-capture-string text key))
        (error
         (whispemacs--show-text text (error-message-string err)))))))

(defun whispemacs--show-text (text reason)
  "Show transcription TEXT in a buffer and report REASON."
  (let ((buffer (get-buffer-create "*whispemacs transcription*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert text)
        (goto-char (point-min))
        (org-mode)))
    (display-buffer buffer)
    (message "Whisper text not captured: %s (see %s)"
             reason (buffer-name buffer))))

(defun whispemacs--fail (buffer file process)
  "Report that transcribing FILE failed.
BUFFER holds Whisper's output; PROCESS supplies the exit status."
  (let ((name (file-name-nondirectory file)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (rename-buffer (format "*whispemacs %s*" name) t))
      (display-buffer buffer))
    (message "Whisper failed to transcribe %s (status %s)%s"
             name
             (process-exit-status process)
             (if (buffer-live-p buffer)
                 (format "; see %s" (buffer-name buffer))
               ""))))

(provide 'whispemacs)
;;; whispemacs.el ends here
