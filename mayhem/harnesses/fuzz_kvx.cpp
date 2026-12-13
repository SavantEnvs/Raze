// Fuzz Raze's KVX voxel loader (R_LoadKVX in source/common/models/voxels.cpp), used for voxel
// sprites/models of every Build game (core/rendering/hw_voxels.cpp voxload, models/model.cpp
// LoadModel), then remap it to the game palette (FVoxel::Remap) and build its true-colour slabs
// (FVoxel::CreateBgraSlabData) as the renderers do.
//
// R_LoadKVX takes a lump number of the engine's virtual file system, so, like the engine mounting
// a loose-file game directory, the harness writes the input as "model.kvx" into a private scratch
// directory, mounts that directory with fileSystem.InitSingleFile (which first drops whatever the
// previous input mounted) and loads the lump.
#include <cstdint>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>
#include "filesystem.h"
#include "palettecontainer.h"
#include "colormatcher.h"
#include "vectors.h"
#include "voxels.h"

// The engine's palette globals, defined in source/common/engine/palettecontainer.cpp. That file
// also holds the translation-table code, which needs the re2c-generated FScanner, so the two
// objects are defined here. LLVMFuzzerInitialize loads a fixed palette into them and points the
// colour matcher at it, as PaletteContainer::SetPalette does at engine start-up.
PaletteContainer GPalette;
FColorMatcher ColorMatcher;

// The engine's console printer (source/common/console/c_console.cpp is SDL/renderer code); the
// loader only uses it for diagnostics.
int Printf(const char *, ...) { return 0; }

static std::string g_dir, g_path;

extern "C" int LLVMFuzzerInitialize(int *, char ***)
{
	for (int i = 0; i < 256; i++)	// a fixed 6x7x6 colour cube + grey ramp, any palette will do
		GPalette.BaseColors[i] = i < 252 ? PalEntry(255, (i / 42) * 51, ((i / 6) % 7) * 42, (i % 6) * 51)
		                                 : PalEntry(255, i, i, i);
	ColorMatcher.SetPalette(GPalette.BaseColors);

	const char *tmp = getenv("TMPDIR");
	std::string tmpl = std::string(tmp && *tmp ? tmp : "/tmp") + "/fuzz_kvx.XXXXXX";
	std::vector<char> buf(tmpl.begin(), tmpl.end());
	buf.push_back(0);
	if (!mkdtemp(buf.data())) abort();
	g_dir = buf.data();
	g_path = g_dir + "/model.kvx";
	return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	FILE *f = fopen(g_path.c_str(), "wb");
	if (!f) abort();
	if (size && fwrite(data, 1, size, f) != size) abort();
	fclose(f);
	// Re-mount per input: InitMultipleFiles calls DeleteAll(), so nothing carries over.
	if (!fileSystem.InitSingleFile(g_dir.c_str())) abort();
	int lump = fileSystem.CheckNumForFullName("model.kvx");
	if (lump < 0) abort();

	FVoxel *voxel = R_LoadKVX(lump);
	if (voxel == nullptr) return 0;
	voxel->Remap();
	voxel->CreateBgraSlabData();
	delete voxel;
	return 0;
}
