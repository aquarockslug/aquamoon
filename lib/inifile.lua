-- inifile.lua - Simple INI file parser/writer
-- Based on inifile by bartbes, public domain
-- https://github.com/bartbes/inifile

local inifile = {}

local function trim(s)
	return s:match("^%s*(.-)%s*$")
end

local function parseBoolean(s)
	s = s:lower()
	if s == "true" or s == "yes" or s == "on" then
		return true
	elseif s == "false" or s == "no" or s == "off" then
		return false
	end
	return nil
end

function inifile.parse(file)
	local data = {}
	local section = "default"
	data[section] = {}

	for line in file:lines() do
		line = trim(line)

		-- Skip empty lines and comments
		if line == "" or line:sub(1, 1) == ";" or line:sub(1, 1) == "#" then
			-- skip
		elseif line:sub(1, 1) == "[" and line:sub(-1) == "]" then
			-- New section
			section = trim(line:sub(2, -2))
			if not data[section] then
				data[section] = {}
			end
		else
			-- Key = value
			local key, value = line:match("^([^=]+)=(.*)$")
			if key and value then
				key = trim(key)
				value = trim(value)

				-- Try to parse as number or boolean
				local num = tonumber(value)
				if num then
					value = num
				else
					local bool = parseBoolean(value)
					if bool ~= nil then
						value = bool
					end
				end

				data[section][key] = value
			end
		end
	end

	return data
end

function inifile.load(filename)
	local file = io.open(filename, "r")
	if not file then return nil end

	local ok, data = pcall(inifile.parse, file)
	file:close()

	if not ok then return nil end
	return data
end

function inifile.save(filename, data)
	local file = io.open(filename, "w")
	if not file then return false end

	-- Write default section first (if exists and has content)
	if data.default and next(data.default) then
		for key, value in pairs(data.default) do
			file:write(string.format("%s = %s\n", key, tostring(value)))
		end
		file:write("\n")
	end

	-- Write other sections
	for section, content in pairs(data) do
		if section ~= "default" and next(content) then
			file:write(string.format("[%s]\n", section))
			for key, value in pairs(content) do
				file:write(string.format("%s = %s\n", key, tostring(value)))
			end
			file:write("\n")
		end
	end

	file:close()
	return true
end

return inifile
