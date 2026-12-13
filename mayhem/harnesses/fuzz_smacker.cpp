// Fuzz Raze's Smacker (.SMK) cutscene decoder (libsmackerdec), driven the way SmkPlayer in
// source/common/cutscenes/movieplayer.cpp drives it.
//
// libsmackerdec reads its file through the engine's virtual file system: FileStream::Open calls
// fileSystem.OpenFileReader(name). So, like the engine mounting a loose-file game directory, the
// harness writes the input as "movie.smk" into a private scratch directory, mounts that directory
// with fileSystem.InitSingleFile (which first drops whatever the previous input mounted), and
// plays the lump by name.
#include <cstdint>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <algorithm>
#include <unistd.h>
#include "filesystem.h"
#include "SmackerDecoder.h"

// The engine's console printer (source/common/console/c_console.cpp is SDL/renderer code);
// libsmackerdec only uses it for diagnostics.
int Printf(const char *, ...) { return 0; }

static std::string g_dir, g_path;

extern "C" int LLVMFuzzerInitialize(int *, char ***)
{
	const char *tmp = getenv("TMPDIR");
	std::string tmpl = std::string(tmp && *tmp ? tmp : "/tmp") + "/fuzz_smacker.XXXXXX";
	std::vector<char> buf(tmpl.begin(), tmpl.end());
	buf.push_back(0);
	if (!mkdtemp(buf.data())) abort();
	g_dir = buf.data();
	g_path = g_dir + "/movie.smk";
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

	// SmkPlayer::SmkPlayer
	SmackerHandle h = Smacker_Open("movie.smk");
	if (!h.isValid) return 0;
	uint32_t w, hgt;
	Smacker_GetFrameSize(h, w, hgt);
	std::vector<uint8_t> frame((size_t)w * hgt + std::max(w, hgt));
	(void)Smacker_GetFrameRate(h);
	uint32_t nFrames = Smacker_GetNumFrames(h);
	uint8_t palette[768];
	Smacker_GetPalette(h, palette);
	std::vector<int16_t> audio;
	uint32_t numAudioTracks = Smacker_GetNumAudioTracks(h);
	bool hassound = false;
	if (numAudioTracks)
	{
		SmackerAudioInfo inf = Smacker_GetAudioTrackDetails(h, 0);
		if (inf.idealBufferSize > 0)
		{
			audio.resize(inf.idealBufferSize / 2);
			hassound = true;
		}
		for (uint32_t i = 1; i < numAudioTracks; ++i) Smacker_DisableAudioTrack(h, i);
	}
	if (!hassound) Smacker_DisableAudioTrack(h, 0);

	// SmkPlayer::Frame + StreamCallback, for at most 64 frames.
	for (uint32_t n = 0; n < nFrames && n < 64; n++)
	{
		Smacker_GetNextFrame(h);
		Smacker_GetPalette(h, palette);
		Smacker_GetFrame(h, frame.data());
		if (hassound) (void)Smacker_GetAudioData(h, 0, audio.data());
	}
	Smacker_Close(h);
	return 0;
}
