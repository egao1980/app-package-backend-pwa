(in-package #:app-package-backend-pwa)

;; The protocol's :around method has validated APPLICATION, made OUTPUT-DIRECTORY and
;; settled what happens to an existing package.
(defmethod build-package (application (backend pwa-backend)
                          &key output-directory overwrite)
  (declare (ignore overwrite))
  (let ((tree (stage-application application backend))
        (path (merge-pathnames (uiop:parse-native-namestring
                                (package-file-name application backend))
                               output-directory)))
    (ecase (pwa-backend-archive backend)
      (:zip
       (let ((octets (compression-protocol:write-archive-bytes
                      (loop for entry in (tree-entries tree)
                            when (eq :file (tree-entry-type entry))
                              collect (list (tree-entry-path entry) (tree-entry-octets entry))) :format :zip :method :deflate)))
         (with-open-file (out path :direction :output :if-exists :supersede
                                   :element-type '(unsigned-byte 8))
           (write-sequence octets out))))
      ((nil)
       (setf path (uiop:ensure-directory-pathname path))
       (write-tree tree path)))
    (make-package-result :path path :application application
                         :backend backend :tree tree)))
