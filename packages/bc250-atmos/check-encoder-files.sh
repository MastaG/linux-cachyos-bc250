#!/bin/bash
# check-encoder-files.sh FOLDER : are the two files ones we know?
ok=0
sha() { sha256sum "$1/$2" 2>/dev/null | cut -d' ' -f1; }
[ "$(sha "$1" DolbyMatEnc.dll)" = 963697fb61ee302699b294b1b6cb59ab42e5eae3a555f6674ed54fc3a3cfacea ] || { echo "DolbyMatEnc.dll: unknown version"; ok=1; }
case $(sha "$1" DolbyMatEngine.dll) in
	09dd48b672360b009995808c0f8994d61fb029ef66f57e1f934d2befcdd7e2e8) ;; # Dolby Access 3.27.14800.0
	342cbc58a19afa2b5b58cef408ef91dcc06c68829520286acabb7178eda7f569) ;; # Dolby Access 3.27.14810.0
	*) echo "DolbyMatEngine.dll: unknown version"; ok=1 ;;
esac
exit $ok
