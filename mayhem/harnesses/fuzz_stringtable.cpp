// Fuzz Raze's string-table loader (FStringTable::LoadStrings in source/common/engine/stringtable.cpp),
// which every game runs at start-up (core/gamecontrol.cpp) over each LANGUAGE lump of the loaded
// game data and mods. A LANGUAGE lump is parsed as a CSV table (ParseLanguageCSV) when it looks like
// one, otherwise as the classic text format through the engine's FScanner (LoadLanguage), so both
// parsers and the script scanner (sc_man.cpp + the re2c-generated sc_man_scanner.h) are reached.
//
// LoadStrings takes the engine's virtual file system, so, like the engine mounting a loose-file mod
// directory, the harness writes the input as "language.csv" into a private scratch directory, mounts
// that directory with fileSystem.InitSingleFile (which first drops whatever the previous input
// mounted) and loads the strings into a fresh FStringTable.
#include <cstdint>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <string>
#include <vector>
#include "filesystem.h"
#include "stringtable.h"
#include "i_interface.h"
#include "engineerrors.h"

// The engine's console printer (source/common/console/c_console.cpp is SDL/renderer code); the
// scanner only uses it for warnings.
int Printf(const char *, ...) { return 0; }

// The engine's callback table, defined in source/common/engine/i_interface.cpp next to CVARs and
// other engine state. Raze never sets CheckGame (only GZDoom does), so the loader sees the same
// all-null table here as in the game.
SystemCallbacks sysCallbacks;

static std::string g_dir, g_path;

extern "C" int LLVMFuzzerInitialize(int *, char ***)
{
	const char *tmp = getenv("TMPDIR");
	std::string tmpl = std::string(tmp && *tmp ? tmp : "/tmp") + "/fuzz_stringtable.XXXXXX";
	std::vector<char> buf(tmpl.begin(), tmpl.end());
	buf.push_back(0);
	if (!mkdtemp(buf.data())) abort();
	g_dir = buf.data();
	g_path = g_dir + "/language.csv";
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

	try
	{
		auto table = std::make_unique<FStringTable>();
		table->LoadStrings(fileSystem, "enu");
		// Look strings up as the game's menus and messages do (GStrings.GetString / localize).
		static const char *const names[] = { "TXT_YES", "PD_BLUEK", "$QUITMSG", "GOTARMOR" };
		for (const char *n : names)
		{
			table->CheckString(n);
			table->localize(n);
		}
	}
	catch (const CRecoverableError &)
	{
		// FScanner::ScriptError on malformed text: the engine reports it and continues.
	}
	return 0;
}
