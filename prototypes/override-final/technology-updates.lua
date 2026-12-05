local technology = require("lib.technology")

-- One recipe index for all technologies: this loop does not change any recipe.
local recipe_index = nil
for _,tech in pairs(data.raw["technology"]) do
    if tech.PlanetsLib_recipe_productivity_effects then 
        recipe_index = recipe_index or technology.build_recipe_productivity_index()
        PlanetsLib.process_technology_recipe_productivity_effects(tech, recipe_index)
    end
    
end