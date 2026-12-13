// Fuzz Raze's Deluxe Animate .ANM decoder (animlib), used for game cutscenes (movieplayer.cpp)
// and ANM textures. Mirrors movieplayer.cpp: the file is loaded into a buffer one byte larger
// than the data (FileData of a lump) and ANIM_LoadAnim modifies that buffer in place.
#include <cstdint>
#include <cstddef>
#include <cstdlib>
#include <cstring>
#include <memory>
#include "animlib.h"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	// Both callers (AnmPlayer in movieplayer.cpp, AnmImage_TryCreate in anmtexture.cpp) read the
	// file with ReadPadded(1) and bail out on "buffer.size() < 4" before calling ANIM_LoadAnim.
	if (size + 1 < 4) return -1;
	uint8_t *buf = (uint8_t *)malloc(size + 1);
	memcpy(buf, data, size);
	buf[size] = 0;
	auto anim = std::make_unique<anim_t>();
	if (ANIM_LoadAnim(anim.get(), buf, size) >= 0)
	{
		int numframes = ANIM_NumFrames(anim.get());
		for (int f = 1; f <= numframes && f <= 64; f++)
			ANIM_DrawFrame(anim.get(), f);
		(void)ANIM_GetPalette(anim.get());
	}
	free(buf);
	return 0;
}
