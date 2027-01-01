(in-package #:app-package-backend-pwa/tests)

(defun octets-at (tree path)
  (tree-entry-octets (tree-entry tree path)))

(deftest the-staged-directory
  (with-fixture (dir bundle)
    (let* ((app (application dir :payloads
                             (list (literal "app.toml" "a = 1" :configuration)
                                   (literal "board.json" "{}" :data))))
           (result (build-package app (make-pwa-backend :scripts '("page.js"))
                                  :output-directory (merge-pathnames "out/" dir)))
           (path (package-result-path result))
           (tree (stage-application app (make-pwa-backend :scripts '("page.js")))))
      (ok (equal "hello-1.2.3-pwa" (first (last (pathname-directory path)))))
      (ok (equal '("app.mir.gz" "config/app.toml" "data/board.json" "favicon.ico"
                   "icons/icon-192.png" "icons/icon-512.png" "icons/maskable-512.png"
                   "index.html" "js/js-bridge.js" "js/modules.js" "manifest.webmanifest"
                   "miser-worker.js" "miser-worker.wasm" "page.js" "pwa.js" "style.css"
                   "sw.js" "worker.js")
                 (file-paths tree))
          "no bundle.sexp and no layout file")
      (ok (every (lambda (file) (uiop:file-exists-p (merge-pathnames file path)))
                 (file-paths tree)))
      (ok (equalp (sort (set-difference (file-paths tree) '("data/board.json" "sw.js")
                                        :test #'string=)
                        #'string<)
                  (coerce (field (constant (tree-file-string tree "sw.js")) "files") 'list))
          "the service worker keeps every file but itself and the data")
      (ok (equal "the world"
                 (subseq (encoding-protocol:decode
                          (compression-protocol:decompress (octets-at tree "app.mir.gz")
                                                           :algorithm :gzip))
                         0 9)))
      (ok (equalp (tree-file-string tree "sw.js")
                  (tree-file-string (stage-application
                                     app (make-pwa-backend :scripts '("page.js")))
                                    "sw.js"))
          "the same description is the same build"))))

(defun pixel (octets x y)
  "The red, green, blue and alpha at X, Y of a PNG."
  (let* ((image (image-protocol:convert-image (image-protocol:decode-image octets) :rgba))
         (start (* 4 (+ x (* y (image-protocol:image-width image))))))
    (coerce (subseq (image-protocol:image-pixels image) start (+ start 4)) 'list)))

(deftest the-icons
  (with-fixture (dir bundle)
    (let ((tree (stage-application (application dir)
                                   (make-pwa-backend :background-color "#102030"))))
      (loop for (path side) in '(("icons/icon-192.png" 192) ("icons/icon-512.png" 512)
                                 ("icons/maskable-512.png" 512))
            for image = (image-protocol:decode-image (octets-at tree path))
            do (ok (equal (list side side) (list (image-protocol:image-width image)
                                                 (image-protocol:image-height image)))
                   path))
      (let ((maskable (octets-at tree "icons/maskable-512.png")))
        (ok (equal '(#x10 #x20 #x30 255) (pixel maskable 20 256)) "ground outside the mask")
        (ok (equal '(200 30 40 255) (pixel maskable 256 256)) "the icon inside"))
      (ok (= 3 (length (image-protocol:image-sequence-frames
                        (image-protocol:decode-frames (octets-at tree "favicon.ico")
                                                      :formats '(:ico)))))))))

(deftest the-applications-own-files-stay
  (with-fixture (dir bundle)
    (let ((tree (stage-application
                 (application dir :payloads (list (literal "index.html" "mine")
                                                  (literal "worker.js" "mine too")
                                                  (literal "icons/maskable-512.png" "drawn")))
                 (make-pwa-backend))))
      (ok (equal "mine" (tree-file-string tree "index.html")))
      (ok (equal "mine too" (tree-file-string tree "worker.js")))
      (ok (equal "drawn" (tree-file-string tree "icons/maskable-512.png"))))))

(deftest compressed-copies
  (with-fixture (dir bundle)
    (let* ((tree (stage-application (application dir)
                                    (make-pwa-backend :precompressed '(:gzip))))
           (paths (file-paths tree)))
      (ok (subsetp '("app.mir" "app.mir.gz" "index.html.gz" "sw.js.gz" "miser-worker.wasm.gz")
                   paths :test #'string=))
      (ok (not (member "icons/icon-192.png.gz" paths :test #'string=)))
      (ok (notany (lambda (path) (uiop:string-suffix-p path ".gz"))
                  (field (constant (tree-file-string tree "sw.js")) "files"))
          "the browser asks for the files by their own names"))))

(deftest a-zip
  (with-fixture (dir bundle)
    (let* ((result (build-package (application dir) (make-pwa-backend :archive :zip)
                                  :output-directory dir))
           (archive (compression-protocol:open-archive (package-result-path result)
                                                       :format :zip)))
      (ok (equal "hello-1.2.3-pwa.zip" (file-namestring (package-result-path result))))
      (ok (search "<!DOCTYPE html>"
                  (encoding-protocol:decode
                   (compression-protocol:read-entry archive "index.html")))
          "the files are in the root of the archive"))))

(deftest a-bad-description-writes-nothing
  (with-fixture (dir bundle)
    (let ((out (merge-pathnames "out/" dir)))
      (ok (signals (build-package (application dir :icons nil) (make-pwa-backend)
                                  :output-directory out)
                   'invalid-application))
      (ok (not (uiop:directory-exists-p out))))))
