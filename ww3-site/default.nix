# The front page and the lineage page of the WW3 GPU Lab (h0ffmann/ww3-gpu), prerendered: the Gleam
# programs here (moved from ww3-gpu's site/) run once on the builder, on node, and write the pages.
# content/ reads the facts from ww3-gpu at the commit below (docs/ADRs.md, docs/WFIPs/, notes/,
# kokkos/ports.tsv, .zenodo.json, CITATION.cff, RELEASES.md, site/data/*.tsv) and writes the content
# module the page is built from; nothing in src/ is typed by hand. A new commit of ww3-gpu shows on
# the site only after a PR here changes rev and hash (`just ww3-pin`). allowedReferences = [ ] fails
# the build if the output names any store path, so gleam and node never reach the closure.
{ lib, stdenvNoCC, fetchFromGitHub, fetchurl, gleam, nodejs, pandoc, python3Packages }:
let
  rev = "64ca7ec99d324405336bbe63235c00fe662c0e05";
  # The number of commits up to rev (`git rev-list --count`), which the page shows; the source has
  # no .git, so `piabrota pins one ww3` counts them and writes it here with rev.
  commits = 1529;
  ww3gpu = fetchFromGitHub {
    owner = "h0ffmann";
    repo = "ww3-gpu";
    inherit rev;
    hash = "sha256-XFxFsVAdYILBUIw7ULTSr5KjdlNCLEedo5sLshD2b0s=";
  };
  mergeSample = fetchurl {
    url = "https://raw.githubusercontent.com/h0ffmann/ww3-gpu/e529111dc3f4c76d82ed23ba9b4e0937231ead10/site/data/merged-prs-2026-12-16.tsv";
    hash = "sha256-tqxZ1KEEFFN1B1OdolTsF2o6xfqrrYrOX5fk1BHJ4B0=";
  };
  # Every hex package either manifest.toml locks, at its checksum, so the build runs offline.
  hex = dir: map
    (p: p // {
      tarball = fetchurl {
        url = "https://repo.hex.pm/tarballs/${p.name}-${p.version}.tar";
        sha256 = lib.toLower p.outer_checksum;
      };
    })
    (lib.importTOML (dir + "/manifest.toml")).packages;
  # What gleam deps download would write in <dir>/build/packages.
  unpack = dir: pkgs: ''
    mkdir -p ${dir}/build/packages
    echo '[packages]' > ${dir}/build/packages/packages.toml
    ${lib.concatMapStrings (p: ''
      mkdir -p ${dir}/build/packages/${p.name}
      tar -xOf ${p.tarball} contents.tar.gz | tar -xzf - -C ${dir}/build/packages/${p.name}
      echo '${p.name} = "${p.version}"' >> ${dir}/build/packages/packages.toml
    '') pkgs}
  '';
in
stdenvNoCC.mkDerivation {
  pname = "ww3-gpu-site";
  version = "0-unstable-${builtins.substring 0 7 rev}";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./gleam.toml ./manifest.toml ./src ./test ./static ./content ./data ./locales ./python-docs ];
  };
  nativeBuildInputs = [ gleam nodejs pandoc python3Packages.sphinx ];

  # The programs read ../../ from site/content, so they run in site/ of a copy of ww3-gpu whose own
  # site code is replaced by this one; ww3-gpu's site/data/*.tsv stay, the locales (locales/<lang>.json) are ours.
  configurePhase = ''
    runHook preConfigure
    export HOME=$TMPDIR
    tree=$TMPDIR/tree
    cp -R --no-preserve=mode ${ww3gpu} $tree
    rm -rf $tree/site/src $tree/site/test $tree/site/static $tree/site/content $tree/site/data/translations
    cp -R --no-preserve=mode . $tree/site/
    ${unpack "$tree/site" (hex ./.)}
    ${unpack "$tree/site/content" (hex ./content)}
    runHook postConfigure
  '';

  # scripts/build_site.sh --check of ww3-gpu, without the formatter checks (CI's job, not the deploy's).
  buildPhase = ''
    runHook preBuild
    export WW3_GPU_REV=${builtins.substring 0 7 rev}
    cp ${mergeSample} "$tree/site/data/merged-prs.tsv"
    export WW3_GPU_COMMITS=${toString commits}
    out_dir=$TMPDIR/out
    mkdir -p $out_dir/lineage
    for lang in pt-BR zh-CN ja-JP; do mkdir -p $out_dir/$lang/lineage; done
    (cd $tree/site/content && gleam test && gleam run --no-print-progress)
    cd $tree/site
    gleam format src/ww3_gpu_site/content.gleam
    gleam test
    gleam run -m ww3_gpu_site/prerender --no-print-progress > $out_dir/index.html
    gleam run -m ww3_gpu_site/prerender_pt_br --no-print-progress > $out_dir/pt-BR/index.html
    gleam run -m ww3_gpu_site/prerender_zh_cn --no-print-progress > $out_dir/zh-CN/index.html
    gleam run -m ww3_gpu_site/prerender_ja_jp --no-print-progress > $out_dir/ja-JP/index.html
    gleam run -m ww3_gpu_site/prerender_lineage --no-print-progress > $out_dir/lineage/index.html
    gleam run -m ww3_gpu_site/prerender_lineage_pt_br --no-print-progress > $out_dir/pt-BR/lineage/index.html
    gleam run -m ww3_gpu_site/prerender_lineage_zh_cn --no-print-progress > $out_dir/zh-CN/lineage/index.html
    gleam run -m ww3_gpu_site/prerender_lineage_ja_jp --no-print-progress > $out_dir/ja-JP/lineage/index.html
    cp -R static/. $out_dir/
    # Sphinx copies local images to _images. GitHub blob pages serve HTML.
    mkdir -p python-docs/charts
    cp "$tree/docs/media"/global-heavy*.png python-docs/charts/
    sed -e '1s/.*/# User guide/' \
      -e 's|(\.\./docs/media/global-heavy|(charts/global-heavy|g' \
      -e 's|(examples/|(https://github.com/h0ffmann/ww3-gpu/blob/'"${rev}"'/python/examples/|g' \
      -e 's|(\.\./|(https://github.com/h0ffmann/ww3-gpu/blob/'"${rev}"'/|g' \
      "$tree/python/README.md" > "$TMPDIR/python-guide.md"
    pandoc --from=gfm --to=rst --output=python-docs/guide.rst "$TMPDIR/python-guide.md"
    sphinx-build -W -b html -d "$TMPDIR/python-doctrees" python-docs "$out_dir/python"
    for chart in global-heavy global-heavy-times global-heavy-compute; do
      cmp "$tree/docs/media/$chart.png" "$out_dir/python/_images/$chart.png"
      grep -Fq "src=\"_images/$chart.png\"" "$out_dir/python/guide.html"
    done
    # ww3-gpu's llms.txt (https://llmstxt.org), byte for byte, at /llms.txt; a pin before the
    # commit that added it has none.
    if [ -f $tree/llms.txt ]; then cp $tree/llms.txt $out_dir/llms.txt; fi
    if [ -f "$tree/site/data/full-model-timing.tsv" ]; then
      mkdir -p "$out_dir/bench"
      cp "$tree/docs/media/full-model-timing.png" "$out_dir/bench/"
      cp "$tree/docs/media"/{gfs-metocean714-*,atlantic-hindcast-*,cpu-batches,marola-batches,rtx4090-monthly,global-heavy,global-heavy-times,global-heavy-compute}.png "$out_dir/bench/"
    fi
    # The Archify figures the page shows, the PNGs committed in ww3-gpu, byte for byte.
    mkdir -p $out_dir/archify
    for slug in $(sed -n 's/^\([a-z0-9-]*\)\t.*/\1/p' $tree/docs/archify/dark.tsv); do
      if [ -f $tree/docs/archify/$slug.png ]; then cp $tree/docs/archify/$slug.png $out_dir/archify/; fi
    done
    for img in $(grep -o 'src="archify/[^"]*"' $out_dir/index.html | cut -d'"' -f2); do
      [ -f "$out_dir/$img" ] || { echo "ww3-site: no $img" >&2; exit 1; }
    done
    for page in index.html pt-BR/index.html zh-CN/index.html ja-JP/index.html; do
      for id in research numbers tools figures port decisions designs cite; do
        grep -q "id=\"$id\"" "$out_dir/$page" || { echo "ww3-site: no #$id in $page" >&2; exit 1; }
      done
    done
    for page in lineage/index.html pt-BR/lineage/index.html zh-CN/lineage/index.html ja-JP/lineage/index.html; do
      grep -q 'id="lineage"' "$out_dir/$page" || { echo "ww3-site: no #lineage in $page" >&2; exit 1; }
    done
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    cp -R $TMPDIR/out $out
    runHook postInstall
  '';

  allowedReferences = [ ];
}
