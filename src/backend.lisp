(in-package #:app-package-backend-pwa)

(defun color-p (value)
  "True for a colour written #rrggbb."
  (and (stringp value)
       (= 7 (length value))
       (char= #\# (char value 0))
       (every (lambda (char) (digit-char-p char 16)) (subseq value 1))))

(defun strings-p (value)
  (and (listp value) (every #'stringp value)))

(defun file-extensions-p (value)
  (and (listp value)
       (every (lambda (entry) (and (consp entry) (strings-p entry) (rest entry))) value)))

(deftype color () '(satisfies color-p))
(deftype strings () '(satisfies strings-p))
(deftype file-extensions () '(satisfies file-extensions-p))

(defclass pwa-backend (package-backend)
  ((entry-function :initarg :entry-function :reader pwa-backend-entry-function)
   (start-function :initarg :start-function :reader pwa-backend-start-function)
   (save-function :initarg :save-function :reader pwa-backend-save-function)
   (short-name :initarg :short-name :reader pwa-backend-short-name)
   (language :initarg :language :reader pwa-backend-language)
   (display :initarg :display :reader pwa-backend-display)
   (theme-color :initarg :theme-color :reader pwa-backend-theme-color)
   (background-color :initarg :background-color :reader pwa-backend-background-color)
   (start-url :initarg :start-url :reader pwa-backend-start-url)
   (styles :initarg :styles :reader pwa-backend-styles)
   (scripts :initarg :scripts :reader pwa-backend-scripts)
   (worker-scripts :initarg :worker-scripts :reader pwa-backend-worker-scripts)
   (update-notice :initarg :update-notice :reader pwa-backend-update-notice)
   (file-extensions :initarg :file-extensions :reader pwa-backend-file-extensions)
   (threads :initarg :threads :reader pwa-backend-threads)
   (host-headers :initarg :host-headers :reader pwa-backend-host-headers)
   (pack-world :initarg :pack-world :reader pwa-backend-pack-world)
   (precompressed :initarg :precompressed :reader pwa-backend-precompressed)
   (archive :initarg :archive :reader pwa-backend-archive))
  (:documentation "Writes installable web applications. See MAKE-PWA-BACKEND."))

(defun make-pwa-backend (&key entry-function start-function save-function short-name
                           (language "en") (display :standalone) (theme-color "#ffffff")
                           (background-color "#ffffff") (start-url "./")
                           styles scripts worker-scripts
                           (update-notice "A new version is ready. It starts when all tabs and windows of this application have been closed.")
                           file-extensions threads host-headers precompressed
                           (pack-world (null precompressed)) archive)
  "A backend that writes web applications which can be installed and start offline.
Their program is a world of cl-repo bundle --target emscripten/wasm32.

ENTRY-FUNCTION, such as \"my-app:entry\", takes the text of each message and returns the
answer; START-FUNCTION is called once with the path of the first configuration file, or
\"\". SAVE-FUNCTION writes the running world to the file whose path it gets, and returns
\"\" or why it did not; the page can then keep that world in the browser. By default they
are the functions ENTRY, START and SAVE among the world's kept ones, and without the last
no world is saved.

STYLES, SCRIPTS: files of the application for the generated page. WORKER-SCRIPTS: files
that the worker loads before the world, for JavaScript functions that Lisp calls.
SHORT-NAME (default: the display name), LANGUAGE, DISPLAY (:standalone, :minimal-ui,
:fullscreen or :browser), THEME-COLOR, BACKGROUND-COLOR (#rrggbb) and START-URL go into
the manifest. UPDATE-NOTICE is the sentence the page shows when a new build is ready;
NIL for none. FILE-EXTENSIONS, a list of (MIME-TYPE EXTENSION...), says which files the
media types of the desktop entry are.

THREADS, a number, runs the world on the virtual machine with that many threads. The
host then has to send the headers of RESPONSE-HEADERS; HOST-HEADERS true says that it
can. PACK-WORLD puts the world in as .gz, for a host that compresses no file of an
unknown type. PRECOMPRESSED, a list of :gzip and :br, adds compressed copies, for a host
that serves them. ARCHIVE is :zip, or NIL for a directory."
  (check-type entry-function (or null string))
  (check-type start-function (or null string))
  (check-type save-function (or null string))
  (check-type short-name (or null string))
  (check-type language string)
  (check-type display (member :standalone :minimal-ui :fullscreen :browser))
  (check-type theme-color color)
  (check-type background-color color)
  (check-type start-url string)
  (check-type styles strings)
  (check-type scripts strings)
  (check-type worker-scripts strings)
  (check-type update-notice (or null string))
  (check-type file-extensions file-extensions)
  (check-type threads (or null (integer 1)))
  (assert (subsetp precompressed '(:gzip :br)) (precompressed)
          'type-error :datum precompressed :expected-type '(member :gzip :br))
  (check-type archive (member nil :zip))
  (make-instance 'pwa-backend
                 :architecture "wasm32"
                 :entry-function entry-function :start-function start-function
                 :save-function save-function
                 :short-name short-name :language language :display display
                 :theme-color theme-color :background-color background-color
                 :start-url start-url :styles styles :scripts scripts
                 :worker-scripts worker-scripts :update-notice update-notice
                 :file-extensions file-extensions :threads threads
                 :host-headers host-headers :pack-world pack-world
                 :precompressed precompressed :archive archive))

(defmethod backend-format ((backend pwa-backend)) :pwa)

(defmethod backend-os ((backend pwa-backend)) :web)

;;; Everything that the service worker keeps is in the root, so that the addresses in the
;;; page are the ones the application's files have, and sw.js may control all of them.
(defmethod role-directory ((backend pwa-backend) application role)
  (declare (ignore application))
  (ecase role
    ((:program :library :helper :resource) "")
    (:configuration "config/")
    (:documentation "doc/")
    (:license "licenses/")
    (:data "data/")))

(defmethod package-file-name (application (backend pwa-backend))
  (format nil "~A-~A-pwa~@[.~(~A~)~]" (application-name application)
          (application-version application) (pwa-backend-archive backend)))

(defun response-headers (backend)
  "The headers that the host has to send with every file, as an alist of strings. The
second and third, for threads, put the page in an origin of its own."
  (check-type backend pwa-backend)
  (append '(("Cache-Control" . "no-cache"))
          (when (pwa-backend-threads backend)
            '(("Cross-Origin-Opener-Policy" . "same-origin")
              ("Cross-Origin-Embedder-Policy" . "require-corp")))))
