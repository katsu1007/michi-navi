# 道と地図のデータ（大きいので、このリポジトリには入れず release「osm」に置いてある）
set -e
gh release download osm -p '*.bin.gz' -D Resources --clobber
gunzip -f Resources/*.bin.gz; ls -la Resources
