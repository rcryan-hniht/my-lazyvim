-- Unified, compact Overseer task templates (all run in the tmux runner pane).
-- Covers: C/C++ (CMake / Make / standalone), Python, JS/TS, C# (.NET), Java.

local overseer = require("overseer")
local TAG = overseer.TAG

local FILETYPES = {
  "c",
  "cpp",
  "make",
  "python",
  "javascript",
  "typescript",
  "javascriptreact",
  "typescriptreact",
  "cs",
  "fsharp",
  "vb",
  "java",
}

local ARGS_PARAM = {
  args = { type = "string", optional = true, desc = "CLI arguments" },
}

local function split_args(args_str)
  if not args_str or args_str == "" then
    return {}
  end
  return vim.split(args_str, "%s+", { trimempty = true })
end

local function append_shell_args(cmd, args_str)
  for _, a in ipairs(split_args(args_str)) do
    cmd = cmd .. " " .. vim.fn.shellescape(a)
  end
  return cmd
end

local function find_up(names, dir)
  return vim.fs.find(names, { upward = true, type = "file", path = dir })[1]
end

local function tmux_task(name, cmd, cwd, tags, priority, extra)
  return vim.tbl_extend("force", {
    name = name,
    priority = priority or 50,
    tags = tags,
    builder = function()
      return {
        name = name,
        cmd = cmd,
        cwd = cwd,
        strategy = { "tmux" },
        components = { "default" },
      }
    end,
  }, extra or {})
end

local function parse_cmake_targets(cmakelists)
  local targets, seen = {}, {}
  local ok, lines = pcall(vim.fn.readfile, cmakelists)
  if not ok then
    return targets
  end
  for _, line in ipairs(lines) do
    local target = line:gsub("#.*$", ""):match("add_executable%s*%(%s*([%w_%-]+)")
    if target and not seen[target] then
      seen[target] = true
      table.insert(targets, target)
    end
  end
  return targets
end

local function parse_make_targets(makefile)
  local targets = {}
  local ok, lines = pcall(vim.fn.readfile, makefile)
  if not ok then
    return targets
  end
  for _, line in ipairs(lines) do
    local target = line:match("^([%w][%w%-_./]*)%s*:[^=]")
    if target and not target:match("^%.") and not target:match("%%") then
      table.insert(targets, target)
    end
  end
  return targets
end

local function detect_js_pm(root)
  if vim.fn.filereadable(root .. "/bun.lockb") == 1 or vim.fn.filereadable(root .. "/bun.lock") == 1 then
    return "bun"
  elseif vim.fn.filereadable(root .. "/pnpm-lock.yaml") == 1 then
    return "pnpm"
  elseif vim.fn.filereadable(root .. "/yarn.lock") == 1 then
    return "yarn"
  end
  return "npm"
end

local function add_c_cpp_tasks(out, ft, dir)
  local cmake = (ft == "c" or ft == "cpp") and find_up("CMakeLists.txt", dir) or nil
  local makefile = find_up({ "Makefile", "makefile" }, dir)

  if cmake then
    local root = vim.fs.dirname(cmake)
    for _, exe in ipairs(parse_cmake_targets(cmake)) do
      table.insert(out, {
        name = "Run " .. exe,
        priority = 10,
        tags = { TAG.BUILD, TAG.RUN },
        params = ARGS_PARAM,
        builder = function(params)
          local cmd = string.format(
            "cmake --build build --target %s && %s",
            vim.fn.shellescape(exe),
            vim.fn.shellescape(vim.fs.joinpath(root, "build", exe))
          )
          cmd = append_shell_args(cmd, params and params.args)
          return {
            name = "Run " .. exe,
            cmd = { "sh", "-c", cmd },
            cwd = root,
            strategy = { "tmux" },
            components = { "default" },
          }
        end,
      })
    end

    table.insert(out, tmux_task("Build", { "cmake", "--build", "build" }, root, { TAG.BUILD }, 20))
    table.insert(out, {
      name = "Configure",
      priority = 40,
      tags = { TAG.BUILD },
      params = {
        werror = { type = "boolean", default = false, desc = "-Werror" },
        sanitize = { type = "boolean", default = false, desc = "ASan + UBSan" },
        fresh = { type = "boolean", default = false, desc = "CMake --fresh" },
      },
      builder = function(params)
        local flags = { "-Wall", "-Wextra", "-g" }
        if params.werror then
          table.insert(flags, "-Werror")
        end
        if params.sanitize then
          table.insert(flags, "-fsanitize=address,undefined")
        end
        local flag_str = table.concat(flags, " ")
        local args = {
          "-S",
          ".",
          "-B",
          "build",
          "-DCMAKE_C_COMPILER=clang",
          "-DCMAKE_CXX_COMPILER=clang++",
          "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON",
          "-DCMAKE_BUILD_TYPE=Debug",
          "-DCMAKE_C_FLAGS=" .. flag_str,
          "-DCMAKE_CXX_FLAGS=" .. flag_str,
        }
        if params.fresh then
          table.insert(args, "--fresh")
        end
        return {
          name = "Configure",
          cmd = { "cmake" },
          args = args,
          cwd = root,
          strategy = { "tmux" },
          components = { "default" },
        }
      end,
    })
    table.insert(out, tmux_task("Clean", { "rm", "-rf", "build" }, root, { TAG.BUILD }, 50))
  end

  if makefile then
    local root = vim.fs.dirname(makefile)
    local make_params = {
      warnings = { type = "boolean", default = true, desc = "-Wall -Wextra -g" },
      werror = { type = "boolean", default = false, desc = "-Werror" },
    }
    local function make_cmd(target, params)
      local cmd = target and { "make", target } or { "make" }
      vim.list_extend(cmd, { "CC=clang", "CXX=clang++" })
      if params.warnings then
        local flags = "-Wall -Wextra -g" .. (params.werror and " -Werror" or "")
        vim.list_extend(cmd, { "CFLAGS=" .. flags, "CXXFLAGS=" .. flags })
      end
      return cmd
    end

    table.insert(out, {
      name = "Make",
      priority = 15,
      tags = { TAG.BUILD },
      params = make_params,
      builder = function(params)
        return {
          name = "Make",
          cmd = make_cmd(nil, params),
          cwd = root,
          strategy = { "tmux" },
          components = { "default" },
        }
      end,
    })
    for _, target in ipairs(parse_make_targets(makefile)) do
      table.insert(out, {
        name = "Make " .. target,
        priority = 25,
        tags = { TAG.BUILD },
        params = make_params,
        builder = function(params)
          return {
            name = "Make " .. target,
            cmd = make_cmd(target, params),
            cwd = root,
            strategy = { "tmux" },
            components = { "default" },
          }
        end,
      })
    end
  end

  if not cmake and not makefile and (ft == "c" or ft == "cpp") then
    table.insert(out, {
      name = "Run file",
      priority = 10,
      tags = { TAG.BUILD, TAG.RUN },
      params = ARGS_PARAM,
      builder = function(params)
        local file = vim.fn.expand("%:p")
        local bin = "/tmp/" .. vim.fn.fnamemodify(file, ":t:r")
        local cc = ft == "cpp" and "clang++ -std=c++20" or "clang"
        local cmd = string.format(
          "%s -Wall -Wextra -g %s -o %s && %s",
          cc,
          vim.fn.shellescape(file),
          vim.fn.shellescape(bin),
          vim.fn.shellescape(bin)
        )
        cmd = append_shell_args(cmd, params and params.args)
        return {
          name = "Run file",
          cmd = { "sh", "-c", cmd },
          cwd = vim.fn.fnamemodify(file, ":h"),
          strategy = { "tmux" },
          components = { "default" },
        }
      end,
    })
  end
end

local function add_python_tasks(out, dir)
  local pyproject = find_up("pyproject.toml", dir)
  local root = pyproject and vim.fs.dirname(pyproject) or dir
  local has_uv = vim.fn.executable("uv") == 1

  table.insert(out, {
    name = "Run file",
    priority = 10,
    tags = { TAG.RUN },
    params = ARGS_PARAM,
    builder = function(params)
      local file = vim.fn.expand("%:p")
      local cmd
      if pyproject and has_uv then
        cmd = { "uv", "run", file }
      else
        local py = "python3"
        for _, v in ipairs({ ".venv", "venv" }) do
          local p = vim.fs.joinpath(root, v, "bin", "python")
          if vim.fn.executable(p) == 1 then
            py = p
            break
          end
        end
        cmd = { py, file }
      end
      vim.list_extend(cmd, split_args(params and params.args))
      return {
        name = "Run file",
        cmd = cmd,
        cwd = root,
        strategy = { "tmux" },
        components = { "default" },
      }
    end,
  })

  if pyproject then
    local test_cmd = has_uv and { "uv", "run", "pytest" } or { "pytest" }
    table.insert(out, tmux_task("Test", test_cmd, root, { TAG.TEST }, 30))
    if has_uv then
      table.insert(out, tmux_task("Sync", { "uv", "sync" }, root, { TAG.BUILD }, 40))
    end
  end
end

local function add_js_ts_tasks(out, ft, dir)
  local pkg = find_up("package.json", dir)
  local root = pkg and vim.fs.dirname(pkg) or dir

  if ft == "javascript" or ft == "typescript" then
    table.insert(out, {
      name = "Run file",
      priority = 10,
      tags = { TAG.RUN },
      params = ARGS_PARAM,
      builder = function(params)
        local cmd = { "bun", "run", vim.fn.expand("%:p") }
        vim.list_extend(cmd, split_args(params and params.args))
        return {
          name = "Run file",
          cmd = cmd,
          cwd = root,
          strategy = { "tmux" },
          components = { "default" },
        }
      end,
    })
  end

  if pkg then
    local pm = detect_js_pm(root)
    local ok_r, lines = pcall(vim.fn.readfile, pkg)
    if ok_r then
      local ok_j, data = pcall(vim.json.decode, table.concat(lines, "\n"))
      if ok_j and type(data.scripts) == "table" then
        local names = vim.tbl_keys(data.scripts)
        table.sort(names)
        for _, script in ipairs(names) do
          table.insert(out, tmux_task(pm .. ": " .. script, { pm, "run", script }, root, { TAG.RUN }, 20))
        end
      end
    end
    table.insert(out, tmux_task(pm .. ": install", { pm, "install" }, root, { TAG.BUILD }, 40))
  end
end

local function add_dotnet_tasks(out, dir)
  local proj = vim.fs.find(function(name)
    return name:match("%.sln$") ~= nil or name:match("%.csproj$") ~= nil
  end, { upward = true, type = "file", path = dir })[1]

  if proj then
    local root = vim.fs.dirname(proj)
    table.insert(out, {
      name = "Run",
      priority = 10,
      tags = { TAG.RUN },
      params = ARGS_PARAM,
      builder = function(params)
        local cmd = { "dotnet", "run" }
        local extra = split_args(params and params.args)
        if #extra > 0 then
          table.insert(cmd, "--")
          vim.list_extend(cmd, extra)
        end
        return {
          name = "Run",
          cmd = cmd,
          cwd = root,
          strategy = { "tmux" },
          components = { "default" },
        }
      end,
    })
    table.insert(out, tmux_task("Build", { "dotnet", "build" }, root, { TAG.BUILD }, 20))
    table.insert(out, tmux_task("Test", { "dotnet", "test" }, root, { TAG.TEST }, 30))
  else
    table.insert(out, {
      name = "Run file",
      priority = 10,
      tags = { TAG.RUN },
      params = ARGS_PARAM,
      builder = function(params)
        local file = vim.fn.expand("%:p")
        local cmd = { "dotnet", "run", file }
        local extra = split_args(params and params.args)
        if #extra > 0 then
          table.insert(cmd, "--")
          vim.list_extend(cmd, extra)
        end
        return {
          name = "Run file",
          cmd = cmd,
          cwd = vim.fn.fnamemodify(file, ":h"),
          strategy = { "tmux" },
          components = { "default" },
        }
      end,
    })
  end
end

local function add_java_tasks(out, dir)
  local gradle = find_up({ "build.gradle.kts", "build.gradle", "settings.gradle.kts", "settings.gradle" }, dir)
  local pom = not gradle and find_up("pom.xml", dir) or nil

  if gradle then
    local root = vim.fs.dirname(gradle)
    local bin = vim.fn.executable(vim.fs.joinpath(root, "gradlew")) == 1 and "./gradlew" or "gradle"
    table.insert(out, tmux_task("Run", { bin, "run" }, root, { TAG.RUN }, 10))
    table.insert(out, tmux_task("Build", { bin, "build" }, root, { TAG.BUILD }, 20))
    table.insert(out, tmux_task("Test", { bin, "test" }, root, { TAG.TEST }, 30))
  elseif pom then
    local root = vim.fs.dirname(pom)
    local bin = vim.fn.executable(vim.fs.joinpath(root, "mvnw")) == 1 and "./mvnw" or "mvn"
    table.insert(out, tmux_task("Run", { bin, "exec:java" }, root, { TAG.RUN }, 10))
    table.insert(out, tmux_task("Build", { bin, "compile" }, root, { TAG.BUILD }, 20))
    table.insert(out, tmux_task("Test", { bin, "test" }, root, { TAG.TEST }, 30))
  end

  table.insert(out, {
    name = "Run file",
    priority = (gradle or pom) and 35 or 10,
    tags = { TAG.RUN },
    params = ARGS_PARAM,
    builder = function(params)
      local file = vim.fn.expand("%:p")
      local cmd = { "java", file }
      vim.list_extend(cmd, split_args(params and params.args))
      return {
        name = "Run file",
        cmd = cmd,
        cwd = vim.fn.fnamemodify(file, ":h"),
        strategy = { "tmux" },
        components = { "default" },
      }
    end,
  })

  if not gradle and not pom then
    table.insert(out, {
      name = "Compile & Run",
      priority = 20,
      tags = { TAG.BUILD, TAG.RUN },
      params = ARGS_PARAM,
      builder = function(params)
        local file = vim.fn.expand("%:p")
        local cls = vim.fn.fnamemodify(file, ":t:r")
        local out_dir = "/tmp/java_build"
        local cmd = string.format(
          "mkdir -p %s && javac -d %s *.java && java -cp %s %s",
          vim.fn.shellescape(out_dir),
          vim.fn.shellescape(out_dir),
          vim.fn.shellescape(out_dir),
          vim.fn.shellescape(cls)
        )
        cmd = append_shell_args(cmd, params and params.args)
        return {
          name = "Compile & Run",
          cmd = { "sh", "-c", cmd },
          cwd = vim.fn.fnamemodify(file, ":h"),
          strategy = { "tmux" },
          components = { "default" },
        }
      end,
    })
  end
end

---@type overseer.TemplateFileProvider
return {
  generator = function(search, callback)
    local ft = search.filetype
    local dir = search.dir
    local out = {}

    if ft == "c" or ft == "cpp" or ft == "make" then
      add_c_cpp_tasks(out, ft, dir)
    elseif ft == "python" then
      add_python_tasks(out, dir)
    elseif ft == "javascript" or ft == "typescript" or ft == "javascriptreact" or ft == "typescriptreact" then
      add_js_ts_tasks(out, ft, dir)
    elseif ft == "cs" or ft == "fsharp" or ft == "vb" then
      add_dotnet_tasks(out, dir)
    elseif ft == "java" then
      add_java_tasks(out, dir)
    end

    callback(out)
  end,
  condition = {
    filetype = FILETYPES,
  },
}
