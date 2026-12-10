# NanoVDB volumes

The programs that write the sparse volumes of `content/volumes/`, with NanoVDB's own header-only writer, so the files are what NanoVDB's tools write and no recording's licence is in question.
They are not part of the build.
Each takes the file to write; the output is the same bytes on every run.

```
git clone --depth 1 --branch v12.0.0 https://github.com/AcademySoftwareFoundation/openvdb
g++ -std=c++17 -O2 -I openvdb/nanovdb make_cloud.cpp -o make_cloud && ./make_cloud content/volumes/cloud.nvdb
g++ -std=c++17 -O2 -I openvdb/nanovdb make_ember.cpp -o make_ember && ./make_ember content/volumes/ember.nvdb
```
