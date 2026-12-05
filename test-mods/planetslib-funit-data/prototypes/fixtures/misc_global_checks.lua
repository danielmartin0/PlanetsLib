-- Data-stage fixture: PlanetsLib.check_global_variables().
--
-- The fixture creates prototypes using the corrected (obsolete) fields and then
-- calls check_global_variables() itself, so it does not have to wait for
-- PlanetsLib's next data-cycle pass. Legacy fields that the current engine
-- refuses to accept are skipped rather than failed.
local results = require("lib.results")

local function contains(list, value)
	for _, entry in ipairs(list or {}) do
		if entry == value then
			return true
		end
	end
	return false
end

local ok, err = pcall(function()
	local _, template = next(data.raw.technology)
	assert(template, "no technology prototype available to copy")

	-- Array-form duplicate science packs are combined, preserving first-seen order.
	local tech = table.deepcopy(template)
	tech.name = "funit-dup-research-array"
	tech.unit = {
		count = 1,
		time = 1,
		ingredients = {
			{ "automation-science-pack", 1 },
			{ "logistic-science-pack", 1 },
			{ "automation-science-pack", 2 },
		},
	}
	tech.localised_description = nil
	data:extend({ tech })

	PlanetsLib.check_global_variables()

	local corrected = data.raw.technology["funit-dup-research-array"]
	assert(#corrected.unit.ingredients == 2, "duplicate array ingredients were not combined")
	assert(
		corrected.unit.ingredients[1][1] == "automation-science-pack"
			and corrected.unit.ingredients[1][2] == 3,
		"duplicate amounts were not summed"
	)
	assert(corrected.unit.ingredients[2][1] == "logistic-science-pack", "first-seen order was not preserved")
	assert(corrected.localised_description, "a correction tooltip was not added")

	-- Dictionary-form ingredients are handled too.
	local tech2 = table.deepcopy(template)
	tech2.name = "funit-dup-research-dict"
	tech2.unit = {
		count = 1,
		time = 1,
		ingredients = {
			{ name = "automation-science-pack", amount = 1 },
			{ name = "automation-science-pack", amount = 4 },
		},
	}
	data:extend({ tech2 })

	PlanetsLib.check_global_variables()

	local corrected2 = data.raw.technology["funit-dup-research-dict"]
	assert(#corrected2.unit.ingredients == 1, "dictionary-form duplicates were not combined")
	assert(corrected2.unit.ingredients[1][2] == 5, "dictionary-form amounts were not summed")

	-- The correction is idempotent.
	PlanetsLib.check_global_variables()
	assert(#corrected2.unit.ingredients == 1, "a second pass changed the ingredient list")

	-- An overridden `helpers` global is detected. The engine's `helpers` methods
	-- are read-only, so replace the whole global rather than clearing a method.
	local saved_helpers = helpers
	_G.helpers = {}
	local helper_ok, helper_err = pcall(PlanetsLib.check_global_variables)
	_G.helpers = saved_helpers

	assert(not helper_ok, "an overridden helpers global should raise an error")
	assert(tostring(helper_err):find("helpers", 1, true), "the error message should mention 'helpers'")
end)
results.record("misc_global_checks", "MISC-1", ok, err)

-- Legacy ItemPrototype::fuel_category and AmbientSound::planet corrections.
-- Skipped (not failed) when the running engine rejects those fields outright.
local legacy_ok, legacy_err = pcall(function()
	local item = table.deepcopy(data.raw.item["iron-plate"])
	-- PlanetsLib attaches a fuel_category guard metatable to item prototypes.
	-- deepcopy copies it, which would make the assignment below take the late-write
	-- path instead of creating a prototype that check_global_variables() corrects.
	setmetatable(item, nil)
	item.name = "funit-fuel-category"
	item.fuel_category = "chemical"
	local item_created = pcall(data.extend, data, { item })

	if item_created then
		PlanetsLib.check_global_variables()
		local corrected = data.raw.item["funit-fuel-category"]
		assert(corrected.fuel_category == nil, "ItemPrototype::fuel_category was not removed")
		assert(contains(corrected.fuel_categories, "chemical"), "fuel_categories was not populated")
		assert(
			contains(PlanetsLib.constants.items_corrected_fuel_category, "funit-fuel-category"),
			"the corrected item was not recorded"
		)
	end

	local sound_template
	for _, sound in pairs(data.raw["ambient-sound"]) do
		sound_template = sound
		break
	end
	assert(sound_template, "no ambient-sound prototype is available for the legacy-field check")
	local sound = table.deepcopy(sound_template)
	sound.name = "funit-legacy-planet-sound"
	sound.planet = "nauvis"
	sound.planets = nil
	local sound_created, sound_err = pcall(data.extend, data, { sound })
	assert(sound_created, "could not create the legacy ambient-sound fixture: " .. tostring(sound_err))
	PlanetsLib.check_global_variables()
	local corrected_sound = data.raw["ambient-sound"]["funit-legacy-planet-sound"]
	assert(corrected_sound.planet == nil, "AmbientSound::planet was not removed")
	assert(contains(corrected_sound.planets, "nauvis"), "AmbientSound::planets was not populated")
end)
results.record("misc_global_checks", "MISC-2", legacy_ok, legacy_err)

-- Correction notes wrap a prototype's description. The ambient-sound note must be added only
-- once per planet (many legacy sounds on one planet used to exceed Factorio's localised string
-- depth limit), and a missing description must fall back to the prototype's default description
-- (or nothing) instead of replacing it with "". The prototypes are temporary data.raw entries
-- removed afterwards, so they do not leak into the loaded game.
local AMBIENT_NOTE = "tooltip.space-location-ambient-sounds-corrected"

local function count_key(value, key)
	if type(value) ~= "table" then
		return 0
	end
	local count = value[1] == key and 1 or 0
	for _, child in ipairs(value) do
		count = count + count_key(child, key)
	end
	return count
end

local function depth(value)
	if type(value) ~= "table" then
		return 0
	end
	local deepest = 0
	for _, child in ipairs(value) do
		deepest = math.max(deepest, depth(child))
	end
	return deepest + 1
end

local function same_localised_string(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if not same_localised_string(a[i], b[i]) then
			return false
		end
	end
	return true
end

local function add_legacy_sounds(planet_name, count, first_index)
	for i = first_index, first_index + count - 1 do
		data.raw["ambient-sound"]["funit-legacy-" .. planet_name .. "-" .. i] = {
			type = "ambient-sound",
			name = "funit-legacy-" .. planet_name .. "-" .. i,
			planet = planet_name,
		}
	end
end

local function remove_legacy_sounds(planet_name, count)
	for i = 1, count do
		data.raw["ambient-sound"]["funit-legacy-" .. planet_name .. "-" .. i] = nil
	end
end

local desc_ok, desc_err = pcall(function()
	local explicit_description = { "space-location-description.nauvis" }
	local planets = {
		["funit-ambient-explicit"] = explicit_description,
		["funit-ambient-default"] = false,
	}
	for name, description in pairs(planets) do
		data.raw.planet[name] = { type = "planet", name = name, localised_description = description or nil }
		add_legacy_sounds(name, 25, 1)
	end

	PlanetsLib.check_global_variables()

	-- A later pass that finds more legacy sounds for the same planet adds no second note.
	for name in pairs(planets) do
		add_legacy_sounds(name, 3, 26)
	end
	PlanetsLib.check_global_variables()

	for name, description in pairs(planets) do
		local planet = data.raw.planet[name]
		local corrected = planet.localised_description
		assert(count_key(corrected, AMBIENT_NOTE) == 1, name .. ": the ambient-sound note must appear exactly once")
		assert(depth(corrected) <= 4, name .. ": the description nests too deeply: " .. depth(corrected))

		-- Another mod wraps the description once more; this must stay within the limit.
		local wrapped = { "", corrected, "wrapped" }
		assert(depth(wrapped) <= 20, name .. ": wrapping the description exceeds the localised string depth limit")

		local expected_inner = description or { "?", { "space-location-description." .. name }, "" }
		assert(
			same_localised_string(corrected[2], expected_inner),
			name .. ": the original or default description was not preserved"
		)
		for _, sound in pairs(data.raw["ambient-sound"]) do
			assert(sound.planet ~= name, name .. ": a legacy sound kept the planet field")
		end
	end
end)
for name in pairs({ ["funit-ambient-explicit"] = true, ["funit-ambient-default"] = true }) do
	data.raw.planet[name] = nil
	remove_legacy_sounds(name, 28)
end
results.record("misc_global_checks", "MISC-DATA-1", desc_ok, desc_err)

-- A fuel_category correction keeps the item's default description, for both the
-- data-stage correction and the late-write guard installed on item prototypes.
local fuel_desc_ok, fuel_desc_err = pcall(function()
	local function add_item(name, fields)
		local item = { type = "item", name = name, stack_size = 1 }
		for k, v in pairs(fields or {}) do
			item[k] = v
		end
		data.raw.item[name] = item
		return item
	end
	local fuel_note = { "tooltip.fuel-categories-corrected" }

	local plain = add_item("funit-fuel-plain", { fuel_category = "chemical" })
	local placed = add_item("funit-fuel-placed", { fuel_category = "chemical", place_result = "wooden-chest" })
	local explicit_description = { "item-description.science" }
	local explicit = add_item("funit-fuel-explicit", { fuel_category = "chemical", localised_description = explicit_description })
	local late = add_item("funit-fuel-late")

	PlanetsLib.check_global_variables()
	-- `late` has no fuel_category yet: now write it, as a mod would in data-final-fixes.
	late.fuel_category = "chemical"

	local function check(item, inner)
		local description = item.localised_description
		assert(description and description[1] == "", item.name .. ": no wrapped description was set")
		assert(same_localised_string(description[2], inner), item.name .. ": the default description was not preserved")
		assert(same_localised_string(description[3], fuel_note), item.name .. ": the correction note is missing")
		assert(item.fuel_category == nil, item.name .. ": fuel_category was not removed")
	end
	check(plain, { "?", { "item-description.funit-fuel-plain" }, "" })
	check(placed, { "?", { "entity-description.wooden-chest" }, "" })
	check(explicit, explicit_description)
	check(late, { "?", { "item-description.funit-fuel-late" }, "" })
end)
for _, name in pairs({ "funit-fuel-plain", "funit-fuel-placed", "funit-fuel-explicit", "funit-fuel-late" }) do
	data.raw.item[name] = nil
end
results.record("misc_global_checks", "MISC-DATA-2", fuel_desc_ok, fuel_desc_err)

-- Legacy FluidBox::minimum_temperature/maximum_temperature move to the machine-level fields.
-- The prototypes are temporary data.raw entries removed afterwards, so the engine never
-- validates them and they do not leak into the loaded game.
local FLUID_NOTE = "tooltip.fluid-box-temperatures-corrected"
local fluid_fixtures = {}
local created_types = {}
local fluid_ok, fluid_err = pcall(function()
	local function add(type_name, name, fields)
		if not data.raw[type_name] then
			data.raw[type_name] = {}
			created_types[type_name] = true
		end
		local prototype = { type = type_name, name = name }
		for k, v in pairs(fields) do
			prototype[k] = v
		end
		data.raw[type_name][name] = prototype
		table.insert(fluid_fixtures, { type_name, name })
		return prototype
	end

	-- An input-temperature type: both limits move to the input fields. A zero limit meant
	-- "no limit" and is dropped, and an existing machine-level value is kept.
	local generator = add("generator", "funit-fluid-temp-generator", {
		fluid_box = { volume = 10, minimum_temperature = 15, maximum_temperature = 0 },
		maximum_input_temperature = 500,
		input_fluid_box = { volume = 10, maximum_temperature = 600 },
		output_fluid_box = { volume = 10, minimum_temperature = 20 },
	})
	-- A thruster: the fuel and oxidizer boxes move to their own fields.
	local thruster = add("thruster", "funit-fluid-temp-thruster", {
		fuel_fluid_box = { volume = 10, minimum_temperature = 5, maximum_temperature = 50 },
		oxidizer_fluid_box = { volume = 10, maximum_temperature = 70 },
		localised_description = { "item-description.science" },
	})
	-- A fluid energy source: its fluid box moves to the energy source's input fields.
	local boiler = add("boiler", "funit-fluid-temp-boiler", {
		energy_source = {
			type = "fluid",
			fluid_box = { volume = 10, minimum_temperature = 100, maximum_temperature = 200 },
			output_fluid_box = { volume = 10, maximum_temperature = 300 },
		},
	})
	-- Each input-temperature type moves fluid_box limits to minimum_input_temperature.
	local input_types = { "generator", "boiler", "mining-drill", "fusion-generator", "fusion-reactor" }
	local input_prototypes = {}
	for _, type_name in ipairs(input_types) do
		input_prototypes[type_name] = add(type_name, "funit-fluid-temp-input-" .. type_name, {
			fluid_box = { volume = 10, minimum_temperature = 7 },
		})
	end
	-- Another type: the limits are removed and nothing gets them. Each fluid_boxes shape gets
	-- its own prototype, so each one has to add the note by itself.
	local assembler = add("assembling-machine", "funit-fluid-temp-assembler", {
		fluid_box = { volume = 10, minimum_temperature = 30 },
	})
	local boxes_direct = add("assembling-machine", "funit-fluid-temp-boxes-direct", {
		fluid_boxes = { { volume = 10, maximum_temperature = 40 } },
	})
	local boxes_nested = add("assembling-machine", "funit-fluid-temp-boxes-nested", {
		fluid_boxes = { { fluid_box = { volume = 10, minimum_temperature = 50 } } },
	})
	-- A prototype without legacy fields gets no note.
	local untouched = add("assembling-machine", "funit-fluid-temp-untouched", {
		fluid_box = { volume = 10 },
		fluid_boxes = { { volume = 10 } },
	})

	PlanetsLib.check_global_variables()
	-- A second pass finds nothing left to correct and adds no second note.
	PlanetsLib.check_global_variables()

	local function assert_no_legacy(box, label)
		assert(box.minimum_temperature == nil and box.maximum_temperature == nil, label .. ": legacy fields remain")
	end
	local function assert_noted(prototype, inner)
		local description = prototype.localised_description
		assert(description and description[1] == "", prototype.name .. ": no wrapped description was set")
		assert(same_localised_string(description[2], inner), prototype.name .. ": the description was not preserved")
		assert(
			same_localised_string(description[3], { FLUID_NOTE }),
			prototype.name .. ": the correction note is missing"
		)
		assert(count_key(description, FLUID_NOTE) == 1, prototype.name .. ": the note must appear exactly once")
	end

	assert(generator.minimum_input_temperature == 15, "generator: minimum_input_temperature was not set")
	assert(generator.maximum_input_temperature == 500, "generator: an existing maximum_input_temperature was replaced")
	assert_no_legacy(generator.fluid_box, "generator fluid_box")
	assert_no_legacy(generator.input_fluid_box, "generator input_fluid_box")
	assert_no_legacy(generator.output_fluid_box, "generator output_fluid_box")
	assert_noted(generator, "")

	assert(thruster.minimum_fuel_temperature == 5, "thruster: minimum_fuel_temperature was not set")
	assert(thruster.maximum_fuel_temperature == 50, "thruster: maximum_fuel_temperature was not set")
	assert(thruster.minimum_oxidizer_temperature == nil, "thruster: minimum_oxidizer_temperature was invented")
	assert(thruster.maximum_oxidizer_temperature == 70, "thruster: maximum_oxidizer_temperature was not set")
	assert_no_legacy(thruster.fuel_fluid_box, "thruster fuel_fluid_box")
	assert_no_legacy(thruster.oxidizer_fluid_box, "thruster oxidizer_fluid_box")
	assert_noted(thruster, { "item-description.science" })

	local source = boiler.energy_source
	assert(source.minimum_input_temperature == 100, "boiler: energy_source minimum_input_temperature was not set")
	assert(source.maximum_input_temperature == 200, "boiler: energy_source maximum_input_temperature was not set")
	assert(source.maximum_temperature == nil, "boiler: the output box limit was copied to the energy source")
	assert_no_legacy(source.fluid_box, "boiler energy_source.fluid_box")
	assert_no_legacy(source.output_fluid_box, "boiler energy_source.output_fluid_box")
	assert_noted(boiler, "")

	for type_name, prototype in pairs(input_prototypes) do
		assert(prototype.minimum_input_temperature == 7, type_name .. ": minimum_input_temperature was not set")
		assert_no_legacy(prototype.fluid_box, type_name .. " fluid_box")
		assert_noted(prototype, "")
	end

	assert(assembler.minimum_input_temperature == nil, "assembler: got an input temperature field")
	assert_no_legacy(assembler.fluid_box, "assembler fluid_box")
	assert_noted(assembler, "")
	assert_no_legacy(boxes_direct.fluid_boxes[1], "fluid_boxes[1]")
	assert_noted(boxes_direct, "")
	assert_no_legacy(boxes_nested.fluid_boxes[1].fluid_box, "fluid_boxes[1].fluid_box")
	assert_noted(boxes_nested, "")

	assert(untouched.localised_description == nil, "untouched: a note was added without a correction")
end)
for _, fixture in ipairs(fluid_fixtures) do
	data.raw[fixture[1]][fixture[2]] = nil
end
for type_name in pairs(created_types) do
	data.raw[type_name] = nil
end
results.record("misc_global_checks", "MISC-DATA-3", fluid_ok, fluid_err)

return true
