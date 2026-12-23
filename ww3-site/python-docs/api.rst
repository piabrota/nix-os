API reference
=============

.. py:module:: ww3_gpu

The ``Kokkos`` selectors in 1.0.0 map to ``ModelRuntime`` values.
Use ``Kokkos.OpenMP`` for CPU execution or ``Kokkos.Hybrid`` for a
Fortran driver with CUDA kernels. ``Kokkos.GPU`` uses standalone CUDA
and requires a prepared custom case and an explicit output directory.
Omit the Kokkos preset for standalone CUDA.

See the `current Python source <https://github.com/h0ffmann/ww3-gpu/tree/v1.0.0/python>`_
for all selectors. The compatibility API below documents the 0.3.1 subset.

WaveRunner
----------

.. py:class:: WaveRunner(root, source=False, prebuilt=None)

   Bind a source checkout or a prebuilt runtime.

   :param root: Directory containing ``scripts/ww3-gpu.sh``.
   :param bool source: Enable source mode, which can invoke the build toolchain.
   :param prebuilt: Override the binary prefix. In prebuilt mode the default is
                    ``root / "prebuilt"``.
   :raises ValueError: Both source mode and a custom prebuilt prefix were requested.

   The constructor resolves the paths against the current working directory.
   Runner and binary-prefix checks occur when a case is launched.

   .. py:method:: from_release(directory, *, tag=None)
      :classmethod:

      Fetch a release into a new subdirectory and initialize the toolchain
      and model submodules. Requires Git and network access.

      :param directory: Parent directory for the checkout. Created as needed.
      :param str tag: Tag in ``vMAJOR.MINOR.PATCH`` form. Defaults to the
                      installed package version with a leading ``v``.
      :returns: A :class:`WaveRunner` in source mode.
      :raises ValueError: The tag format is invalid.
      :raises subprocess.CalledProcessError: A Git command failed.

   .. py:method:: from_main(directory)
      :classmethod:

      Fetch the current main commit into a fresh detached checkout and
      initialize its toolchain and model submodules. Requires Git and network
      access.

      :param directory: Parent directory for the checkout. Created as needed.
      :returns: A :class:`WaveRunner` in source mode.
      :raises subprocess.CalledProcessError: A Git command failed.

   .. py:property:: source_commit
      :type: str

      Git commit ID of the source checkout.

      :raises ValueError: The runner is in prebuilt mode.
      :raises subprocess.CalledProcessError: Git could not resolve the checkout's HEAD.

   .. py:method:: detect_model_runtime()
      :staticmethod:

      :returns: ``ModelRuntime.KOKKOS_CUDA`` when Linux and ``nvidia-smi -L``
                report a visible device, otherwise ``ModelRuntime.KOKKOS_OPENMP``.
                This probe selects a backend. The corresponding model
                executables must be available separately.

   .. py:method:: run_ocean_wave_forecast(runtime=ModelRuntime.KOKKOS_OPENMP, *, case=BuiltInCase.SMOKE, kokkos=None, output_dir=None, build_only=False, check=True, capture_output=False)

      Run one WAVEWATCH III case.

      :param ModelRuntime runtime: Model and execution backend.
      :param case: A :class:`BuiltInCase` or :class:`CustomCase`.
      :param kokkos: A :class:`KokkosPreset`. Omit to use the runner's default.
      :param output_dir: Override the output root set by ``WW3GPU_RUNS``.
                          Use distinct roots for concurrent runs of the same case.
      :param bool build_only: Prepare the executables and exit before model
                             execution. Prebuilt mode checks existing programs.
      :param bool check: Raise on nonzero exit status.
      :param bool capture_output: Capture both streams as bytes. Otherwise the
                                 child inherits the parent streams.
      :returns: A ``subprocess.CompletedProcess[bytes]`` with the exit status.
                Inspect ``stdout`` and ``stderr`` when capture is enabled.
      :raises TypeError: The runtime, case, or preset has the wrong type.
      :raises ValueError: A Kokkos preset was used with a Fortran backend or
                          automatic wind retrieval was requested in prebuilt mode.
      :raises FileNotFoundError: The runner script, prebuilt prefix, or Bash is missing.
      :raises subprocess.CalledProcessError: The runner failed and ``check=True``.

   .. py:method:: fetch_latest_wind_forecast(duration, *, source=WindForecastSource.ECMWF_IFS, cycle=WindForecastCycle.UTC_00, bounds=None)

      Fetch the latest available forecast at the chosen UTC cycle and prepare
      a WW3 wind forcing file. Requires a source checkout and network access.
      The method enters the pinned Nix shell if a required conversion tool
      is absent from PATH.

      :param ForecastDuration duration: Forecast horizon.
      :param WindForecastSource source: Wind forecast provider.
      :param WindForecastCycle cycle: UTC initialization hour. Seven-day
                                      forecasts require 00 or 12 UTC.
      :param bounds: Optional :class:`WindForecastBounds` for a geographic subset.
      :returns: A ``pathlib.Path`` to the prepared wind forcing file.
      :raises TypeError: An argument has the wrong type.
      :raises ValueError: The runner is prebuilt or the cycle cannot serve the horizon.
      :raises FileNotFoundError: A required command or the expected output file is missing.
      :raises subprocess.CalledProcessError: The downloader failed.

   .. py:method:: run_quarter_degree_benchmark(duration, *runtimes, members=1, threads=None, repeats=3, capture_output=False)

      Time one or more backends on a shared synthetic quarter-degree case.
      Requires a source checkout and the selected native toolchains.

      :param ForecastDuration duration: Simulated forecast horizon.
      :param runtimes: Positional :class:`BenchmarkRuntime` values. Omit to
                       select all four. Duplicate selections are removed in input order.
      :param int members: Number of ensemble members.
      :param threads: Thread count. Omit to use the benchmark script's default.
      :param int repeats: Number of timing repetitions.
      :param bool capture_output: Capture both streams as bytes.
      :returns: A ``subprocess.CompletedProcess[bytes]``.
      :raises ValueError: The runner is in prebuilt mode.
      :raises TypeError: The duration or a runtime has the wrong type.
      :raises subprocess.CalledProcessError: The benchmark script failed.

Configuration types
-------------------

.. py:class:: BuiltInCase

   Named runner cases. Availability depends on the runtime bundle.
   Prebuilt mode declines ``COAST``.

   .. py:attribute:: SMOKE
      :value: "smoke"
   .. py:attribute:: FULL
      :value: "full"
   .. py:attribute:: COAST
      :value: "coast"

.. py:class:: CustomCase(*, directory, wind=None, temperature=None)

   Describe a custom case. Relative paths use the caller's working directory
   when the wave runner launches.

   :param directory: Case directory with ``ww3_grid.nml`` and ``ww3_shel.nml``.
   :param wind: Local wind forcing path or a :class:`WindForecastSource` for
                automatic retrieval in source mode.
   :param temperature: Local temperature forcing path.

.. py:class:: ModelRuntime

   Model and backend combinations accepted by the forecast runner.

   .. py:attribute:: NOAA_FORTRAN

      NOAA WW3 reference on CPU.

   .. py:attribute:: METOCEAN_FORTRAN

      MetOcean WW3 on CPU.

   .. py:attribute:: KOKKOS_OPENMP

      WW3-GPU with OpenMP.

   .. py:attribute:: KOKKOS_CUDA

      WW3-GPU with CUDA.

   .. py:property:: uses_kokkos
      :type: bool

      True for either Kokkos backend.

.. py:class:: KokkosPreset

   Select a group of ported routines supported by the chosen build.
   Use ``RESIDENT`` for noninteractive CUDA runs.

   .. py:attribute:: ALL
      :value: "all"
   .. py:attribute:: NONE
      :value: "none"
   .. py:attribute:: GPU
      :value: "gpu"
   .. py:attribute:: RESIDENT
      :value: "resident"

.. py:class:: ForecastDuration

   Simulation or forcing horizon in hours.

   .. py:attribute:: TWENTY_FOUR_HOURS
      :value: 24
   .. py:attribute:: SEVEN_DAYS
      :value: 168

.. py:class:: WindForecastSource

   Supported automatic wind forcing provider.

   .. py:attribute:: ECMWF_IFS
      :value: "ifs"

.. py:class:: WindForecastCycle

   Initialization hour in UTC.

   .. py:attribute:: UTC_00
      :value: "00"
   .. py:attribute:: UTC_06
      :value: "06"
   .. py:attribute:: UTC_12
      :value: "12"
   .. py:attribute:: UTC_18
      :value: "18"

.. py:class:: WindForecastBounds(*, west, east, south, north)

   Geographic subset for wind retrieval.

   :param float west: Western longitude in degrees.
   :param float east: Eastern longitude in degrees.
   :param float south: Southern latitude in degrees.
   :param float north: Northern latitude in degrees.
   :raises ValueError: The bounds must satisfy
                       ``-180 <= west < east <= 180`` and
                       ``-90 <= south < north <= 90``.

   .. py:method:: as_coordinates()

      :returns: A string of comma-separated coordinates in west, east,
                south, north order, formatted to four decimal places.

.. py:class:: BenchmarkRuntime

   Backends timed by the quarter-degree benchmark.

   .. py:attribute:: NOAA_FORTRAN
      :value: "noaa"
   .. py:attribute:: METOCEAN_FORTRAN
      :value: "metocean"
   .. py:attribute:: KOKKOS_OPENMP_RESIDENT
      :value: "openmp"
   .. py:attribute:: KOKKOS_CUDA_RESIDENT
      :value: "cuda"

Compatibility functions
-----------------------

.. py:function:: run(runtime, *, prebuilt=None, case=None, case_dir=None, gpu=False, kokkos=None, wind=None, temp=None, repeat=1, timers=False, build_only=False, output_dir=None, check=True, capture_output=False)

   Launch prebuilt WW3-GPU. Path arguments accept strings or text path-like objects.

   :param runtime: Runtime root containing ``scripts/ww3-gpu.sh``.
   :param prebuilt: Binary prefix. Defaults to ``prebuilt/`` under the runtime root.
   :param case: Built-in case name. Defaults to ``"smoke"`` when no custom case is given.
   :param case_dir: Directory for a custom case. Mutually exclusive with ``case``.
   :param bool gpu: Select CUDA. The default selects OpenMP.
   :param str kokkos: Preset or part list understood by the shell runner.
   :param wind: Wind forcing path for a custom case.
   :param temp: Temperature forcing path for a custom case.
   :param int repeat: Repeat count from 1 through 99. Repeats above one
                      require a compatible MetOcean comparison runtime.
   :param bool timers: Request timing breakdown. Requires ``repeat=1``.
   :param bool build_only: Check required prebuilt programs and exit before running the case.
   :param output_dir: Override the run output root.
   :param bool check: Raise on nonzero exit status.
   :param bool capture_output: Capture standard output and error as bytes.
   :returns: A ``subprocess.CompletedProcess[bytes]``.
   :raises ValueError: Case, forcing, or timing arguments conflict or are out of range.
   :raises FileNotFoundError: The runner script, prebuilt prefix, or Bash is missing.
   :raises subprocess.CalledProcessError: The runner failed and ``check=True``.

.. py:function:: run_cli(runtime, args, *, prebuilt=None, source=False, output_dir=None, check=True, capture_output=False)

   Pass an argument vector directly to the shell runner. The child inherits
   environment settings such as ``OMP_NUM_THREADS`` and ``WW3GPU_RUNS``.

   :param runtime: Runtime root containing ``scripts/ww3-gpu.sh``.
   :param args: Sequence of string or text path-like argument tokens in command
                order. For help, pass ``["--help"]`` with ``check=False``
                because the runner reports help with a nonzero status.
   :param prebuilt: Binary prefix override in prebuilt mode.
   :param bool source: Use a full source checkout with its normal build behavior.
   :param output_dir: Override the run output root.
   :param bool check: Raise on nonzero exit status.
   :param bool capture_output: Capture standard output and error as bytes.
   :returns: A ``subprocess.CompletedProcess[bytes]``.
   :raises TypeError: The argument vector is a single string or bytes object,
                      or a token cannot be converted to a path.
   :raises ValueError: Source mode and a prebuilt prefix were both requested.
   :raises FileNotFoundError: The runner script, required prebuilt prefix, or Bash is missing.
   :raises subprocess.CalledProcessError: The runner returned a nonzero status and ``check=True``.
