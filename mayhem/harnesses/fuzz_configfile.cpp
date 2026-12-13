// Fuzz Raze's INI/config parser (FConfigFile::ReadConfig), which reads raze.ini and the game
// config files: sections, key=value entries, multi-line "<<<END" values and long lines.
// A subclass reads the input from memory, as the engine's own config subclasses do.
#include <cstdint>
#include <cstddef>
#include "configfile.h"
#include "files.h"

class FuzzConfig : public FConfigFile
{
public:
	bool Load(const uint8_t *data, size_t size)
	{
		FileReader fr;
		if (!fr.OpenMemory(data, size)) return false;
		return ReadConfig(&fr);
	}
};

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	FuzzConfig cfg;
	if (!cfg.Load(data, size)) return 0;
	// Walk everything the parser built, like the engine does when applying a config.
	if (cfg.SetFirstSection())
	{
		do
		{
			(void)cfg.GetCurrentSection();
			const char *key, *value;
			while (cfg.NextInSection(key, value))
				(void)cfg.GetValueForKey(key);
		} while (cfg.SetNextSection());
	}
	// Copying and lookups of well-known sections exercise the stored entries again.
	FuzzConfig copy;
	copy = cfg;
	if (copy.SetSection("GlobalSettings")) (void)copy.GetValueForKey("vid_fps");
	return 0;
}
