# app-package-backend-pwa

Installable web applications that start with no network, for [app-package-protocol](https://github.com/egao1980/app-package-protocol): describe an application once, get the directory to put on any static host. The program is a Lisp image in a web worker, a world of `cl-repo bundle --target emscripten/wasm32`.

## Load

```lisp
(asdf:load-system "app-package-backend-pwa")
(asdf:load-system "compression-backend-chipz") ; a deflate codec
(asdf:load-system "image-backend-lisp")        ; a PNG codec
(asdf:load-system "html-backend-plump")        ; an HTML parser, for the checks of the page
```

The codecs are your choice. `:precompressed '(:br)` also needs a Brotli one, such as `cl-stack-brotli`.

## Example

The world is built with cl-repo 0.59.0 or later. `:keep-functions` names the two functions that are called from outside, and `:after-load` a file that copies the JavaScript your libraries need:

```lisp
;; my-app.asd
:properties (:cl-repo (:bundle (:name "app"
                                :keep-functions ("my-app:start" "my-app:entry")
                                :after-load "web/js-modules.lisp")))

;; web/js-modules.lisp: the JavaScript halves of the loaded systems, the bridge first
(let ((js (concatenate 'string *bundle-directory* "js/"))
      (files (mapcar #'js-bridge-protocol:js-module-pathname
                     (stable-sort (js-bridge-protocol:js-modules)
                                  (lambda (a b)
                                    (and (string= a "js-bridge") (string/= b "js-bridge")))
                                  :key #'js-bridge-protocol:js-module-name))))
  (ensure-directories-exist js)
  (dolist (file files)
    (uiop:copy-file file (concatenate 'string js (file-namestring file))))
  (with-open-file (out (concatenate 'string js "modules.js")
                       :direction :output :if-exists :supersede)
    (format out "importScripts(~{'js/~a'~^, ~});~%" (mapcar #'file-namestring files))))
```

```lisp
(defpackage #:my-packaging
  (:use #:cl #:app-package-protocol #:app-package-backend-pwa))
(in-package #:my-packaging)

(defparameter *bundle*
  (bundle-application ; of app-package-protocol/bundle
   "my-app" :directory #p"my-app/" :output #p"build/world/"
   :target "emscripten/wasm32" :miser #p"miser/" :work #p"build/work/"))

(defparameter *app*
  (make-application
   :name "my-app" :version "1.2.3" :display-name "My application"
   :summary "Says hello"
   :payloads (list (make-payload :source *bundle* :role :program)
                   (make-payload :source #p"www/")) ; page.js, style.css
   :entry-points (list (make-entry-point :name "my-app" :executable "app.mir" :kind :gui))
   :icons (make-icon-set :sources '(#p"icon-512.png"))))

(defparameter *backend*
  (make-pwa-backend :theme-color "#1f3a5f" :styles '("style.css") :scripts '("page.js")))

(package-result-path (build-package *app* *backend* :output-directory #p"dist/"))
;; => #P".../dist/my-app-1.2.3-pwa/"
```

```
my-app-1.2.3-pwa/
  index.html            the page: title, icons, styles, scripts, <div id="app">
  manifest.webmanifest
  pwa.js                starts the worker, registers sw.js, says when a new build is ready
  worker.js             starts the virtual machine and the world
  sw.js                 keeps the files for a start with no network
  miser-worker.js  miser-worker.wasm  app.mir.gz  js/
  icons/                192, 512, and a maskable one with the icon in the middle 80 %
  favicon.ico
  page.js  style.css    yours
```

The page's script:

```js
const lisp = pwa.start({ greeting: 'Hello' });  // what (config.get) gives to Lisp
lisp.onpost = (value) => { /* (js-call "page.post" value) in Lisp */ };
await lisp.ready;
const answer = await lisp.call('greet', { name: 'Ada' });
```

What the worker has to own, such as a canvas that Lisp draws on, is moved to it. A script of `:worker-scripts` takes it, and can post to the page too:

```js
// the page
const lisp = pwa.start({}, { transfer: () => ({ canvas: element.transferControlToOffscreen() }) });
lisp.onpost = ({ note }) => { … };
// the worker script, here for canvas-backend-html and ui-backend-rendered-html
pwaWorker.ontransfer = ({ canvas }) => htmlCanvas.attach('main', canvas); // before the world starts
renderedUi.install(jsBridge, (note) => pwaWorker.post({ note }));
```

`transfer` is called again when a saved world did not start and a second worker takes over. What was moved is gone then: give a new canvas in place of the old one.

The world keeps the name of its work directory. Give a `:work` outside your home directory, or your user name is in what you publish.

An `index.html`, `worker.js`, `favicon.ico` or icon of your own among the payloads is used in place of the generated one. Your page has to link `manifest.webmanifest` and load `pwa.js`.

## Saved worlds

A person can keep the running image in the browser and go on with it after a reload, offline too. The application has a third kept function, `save`:

```lisp
;; :keep-functions ("my-app:start" "my-app:entry" "my-app:save")
(defun save (path)                    ; called between two messages
  (miser-exe:save-the-world path)
  "")                                 ; or a text that says why it cannot be saved now
```

```js
const lisp = pwa.start();             // starts the saved world when there is one
await lisp.ready;
lisp.saved;                           // { state: 'started', savedAt: '2027-01-01T12:30:00.000Z', bytes: 8288856, problem: null }
await lisp.saveWorld();               // the new lisp.saved; an Error says why it was not saved
await lisp.forgetWorld();
pwa.start({}, { savedWorld: false }); // the shipped world, this time
```

| `lisp.saved.state` | |
|---|---|
| `none` | nothing is saved |
| `started` | this world started from the saved one |
| `saved` | this world was saved since it started |
| `kept` | there is a saved world, and the page asked for the shipped one |
| `other-build` | the saved one belongs to another build. The shipped one started |
| `broken` | the saved one did not start, `problem` says why. The shipped one started, in a new worker |
| `in-use` | another tab has the saved world. This one started the shipped one and cannot save |
| `unavailable` | the browser keeps no files here, as in some private windows |

- **The start function is called in a saved world too.** Threads, timers, open calls to JavaScript and the files of the VM are not in it. Save with the global variables of `js-bridge-protocol` and `event-protocol` set to `NIL`, so that `start` makes their values anew. [`harness/web-worker-repl`](https://github.com/egao1980/cl-stack-demos/tree/main/harness/web-worker-repl) does.
- **One build.** Any other content of the package's files is another build, because a world fits one virtual machine and one set of scripts.
- **A cut-off save** leaves the old world: the new one goes into a second file, and counts once it is complete. So the browser needs room for two.
- **A world that hangs at its start** is not found out. The page can offer a button that starts again with `savedWorld: false`.
- It is packed with gzip, in the origin private file system, and is sent nowhere. `saveWorld` asks the browser to make the storage persistent; otherwise it may delete it when it needs room.

## Roles

| Payload role | Goes to | Kept for a start with no network |
|---|---|---|
| `:program`, `:library`, `:helper`, `:resource` | the root | yes |
| `:configuration` | `config/` | yes; the worker also writes them below `/config/` for Lisp, and the start function gets the path of the first one by name |
| `:data` | `data/` | no: documents that change by themselves, which the program fetches |
| `:documentation`, `:license` | `doc/`, `licenses/` | no |

## Options of `make-pwa-backend`

| Option | Default | |
|---|---|---|
| `:entry-function`, `:start-function`, `:save-function` | the kept functions named `entry`, `start` and `save` | what the worker calls |
| `:short-name`, `:language`, `:display`, `:theme-color`, `:background-color`, `:start-url` | display name, `"en"`, `:standalone`, white, white, `"./"` | manifest and page |
| `:styles`, `:scripts` | none | files the generated page loads |
| `:worker-scripts` | none | files the worker loads before the world, after the JavaScript of the Lisp systems. They have `pwaWorker.ontransfer` and `pwaWorker.post` |
| `:update-notice` | an English sentence | `NIL`: say nothing, only the `pwa-update` event |
| `:file-extensions` | none | `(("text/csv" ".csv"))`: the files of the desktop entry's media types |
| `:threads` | none | a number: use `miser-worker-threads` |
| `:host-headers` | no | your host can send `(response-headers backend)` |
| `:pack-world` | yes, unless `:precompressed` | ship `app.mir.gz`; the worker unpacks it |
| `:precompressed` | none | `:gzip`, `:br` copies beside the files, for hosts that serve them |
| `:archive` | directory | `:zip` |

## Refused

`validate-application` and `build-package` signal `invalid-application`, with nothing written, for:

| Kind | |
|---|---|
| `:missing-icons`, `:small-icon` | no icon, or none of 512 pixels: browsers do not offer to install it |
| `:not-a-world` | the program is not a world of `cl-repo bundle` |
| `:missing-entry-function`, `:function-not-kept` | the world has no such function: add it to `:keep-functions` |
| `:missing-file` | the virtual machine, `js/modules.js` or a worker script is not there |
| `:page-file` | the page loads a file that is missing, outside the application or not kept |
| `:page-without-file` | your page does not use the manifest or `pwa.js` |
| `:bad-start-url` | outside the application's scope, or no such page |
| `:reserved-path` | a payload is named like a file only the backend writes, such as `sw.js` |

Warned about (`unsupported-feature`): commands on PATH, console programs, services, autostart, operating system requirements, install hooks; URL schemes other than `web+…` and the browsers' list; media types with no `:file-extensions`; `:threads` with no `:host-headers`.

## Updates

- `sw.js` names its cache after the content of the kept files. The same files give the same build.
- A new build is downloaded whole beside the running one. It takes over when every tab and window of the application was closed, so a page never mixes two builds. The page shows `:update-notice`.
- If a download fails, the old build stays.
- The manifest has no `id`: one would be resolved against the host's root, and two applications on one host could collide.

## The host

- HTTPS, or localhost. Opened from a file, the page says so.
- Any directory of the host will do; every address in the files is relative.
- Send `Cache-Control: no-cache` if you can. A host that lets browsers keep files for some minutes, as GitHub Pages does, also works: `sw.js` and the files of a new build are asked for past the HTTP cache.
- Threads need `Cross-Origin-Opener-Policy` and `Cross-Origin-Embedder-Policy` on every answer: `(response-headers backend)`. GitHub Pages cannot send them. Without them the page says what is missing.

## Demo

[`harness/pwa-packaging`](https://github.com/egao1980/cl-stack-demos/tree/main/harness/pwa-packaging): a departures board, packaged, installed, started offline and updated in a browser.

## Tests

```sh
cl-repo test
```
