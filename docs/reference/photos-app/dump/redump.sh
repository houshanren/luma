#!/bin/sh
# 重新抓取系统「照片」的类结构。
# 只读系统框架，不修改系统文件。
#
# 产物：
#   inventory/<Framework>.txt          每个框架一行一个类（类名 : 父类 inst=方法数）
#   methods/<Framework>.methods.txt    关键框架的全量实例方法名
#   photosuicore-pxg-classes.txt       早期关键词导出（含协议 / 类方法）
#   photosuiprivate-grid-classes.txt   同上
set -e

cd "$(dirname "$0")"
CACHE="${TMPDIR:-/tmp}/luma-photos-dump"
mkdir -p "$CACHE"

swiftc -O inventory.swift -o "$CACHE/inventory"
swiftc -O pxdump.swift -o "$CACHE/pxdump"
swiftc -O ui_dump.swift -o "$CACHE/pxuidump"

# 逐个框架单独起进程：某个框架 dlopen 崩溃不会影响其它框架。
FRAMEWORKS="Photos PhotosUI PhotosUICore PhotosUIPrivate PhotosUIFoundation \
PhotosUIComponents PhotosUIEdit PhotosSwiftUICore PhotosPlayer PhotosImagingFoundation \
PhotosFormats PhotosIntelligence PhotosIntelligenceCore PhotosKnowledgeGraph \
PhotosMediaFoundation PhotosRendering PhotosGenerativeServices PhotosSpatialMedia \
PhotosSpatialMediaCore PhotosSpatialMediaEditing PhotoFoundation PhotoFoundationLegacy \
PhotoImaging PhotoLibraryServices PhotoLibraryServicesCore PhotoPrintProduct \
PAImaging PAImagingCore NeutrinoCore NeutrinoKit Geode GeoKit Mondrian \
MediaConversionService LibraryRepair CPAnalytics GridZero Tungsten Slideshows UXKit \
_PhotosUIPrivate_SwiftUI PhotoAnalysis MediaAnalysisPhotosServices PhotosGraph \
CloudPhotoLibrary CloudPhotoServices CMPhoto"

# 需要导出全量方法名的框架：渲染引擎 / 数据层 / 像素管线 / 智能 / 播放 / 云。
METHOD_FRAMEWORKS="PhotosUICore PhotoLibraryServices PhotoImaging NeutrinoCore \
PhotosIntelligence PhotosGraph PhotosPlayer PhotosUIEdit PhotosUIFoundation PAImaging \
CloudPhotoLibrary PhotosUIPrivate PhotosFormats GridZero Tungsten PhotoAnalysis"

for f in $FRAMEWORKS; do
    "$CACHE/inventory" inventory "$f" || echo "inventory failed: $f"
done

for f in $METHOD_FRAMEWORKS; do
    "$CACHE/inventory" methods "$f" --methods || echo "methods failed: $f"
done

PXDUMP_OUT="$CACHE/photosuicore-pxg-classes.txt" "$CACHE/pxdump"
PXDUMP_OUT="$CACHE/photosuiprivate-grid-classes.txt" "$CACHE/pxuidump"

cp "$CACHE/photosuicore-pxg-classes.txt" photosuicore-pxg-classes.txt
cp "$CACHE/photosuiprivate-grid-classes.txt" photosuiprivate-grid-classes.txt

echo "--- inventory"
wc -l inventory/*.txt | tail -1
echo "--- methods"
wc -l methods/*.methods.txt | tail -1