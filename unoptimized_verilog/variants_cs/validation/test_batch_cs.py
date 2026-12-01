"""Fast batch regressions. No Synopsys installation required."""
from pathlib import Path
import os
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

CS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(CS))
from classify_cs import compile_status, electrical_status, equivalence_status, timing_status


class BatchTests(unittest.TestCase):
    def test_job_id_is_isolated_from_sourced_variables(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            ids = ("nwb_ABC_0.9ns_16pe", "nwb_ABCE_0.8ns_16pe")
            (root / "jobs.txt").write_text("".join(f"{job} 0.9 150000 1 2 16\n" for job in ids))
            for job in ids:
                job_dir = root / job / "unoptimized_verilog/synth"
                job_dir.mkdir(parents=True)
                # Reproduce the old collision and an additional collision with
                # the new local variable to check the actual scoping fix.
                (job_dir / "dc_synth.tcl").write_text(
                    'set name {cl[1].u_cluster/local_control.u_control}\nset job_id clobbered\n'
                )
            script = f"""
rename source tcl_source
proc source {{args}} {{uplevel 1 [list tcl_source [lindex $args end]]}}
tcl_source {{{CS / 'batch_driver.tcl'}}}
"""
            result = subprocess.run(
                ["tclsh"], input=script, check=True, text=True, capture_output=True,
                env={**os.environ, "CS_BATCH_DIR": tmp},
            )
            self.assertEqual(result.stderr, "")
            self.assertEqual(result.stdout.splitlines(), [
                f"=== BATCH {event} {job} ===" for job in ids for event in ("BEGIN", "END")
            ])

    def test_compile_status(self):
        completed = "=== BATCH BEGIN job ===\n=== BATCH END job ===\n"
        self.assertEqual(compile_status(completed, "job", "module top; endmodule"), "SUCCESS")
        self.assertEqual(compile_status(completed, "other", "module top; endmodule"), "INCOMPLETE")
        self.assertEqual(compile_status(completed, "job", ""), "INCOMPLETE")
        self.assertEqual(compile_status(completed + "Error: Tcl failure", "job", "netlist"), "FAILED")
        self.assertEqual(compile_status(completed, "job", "GTECH_OR2"), "FAILED")

    def test_missing_report_is_not_a_failed_compile(self):
        with TemporaryDirectory() as tmp:
            job = Path(tmp) / "job"
            synth = job / "unoptimized_verilog/synth"
            (synth / "netlist").mkdir(parents=True)
            (synth / "reports").mkdir()
            (synth / "compile.log").write_text("=== BATCH BEGIN job ===\n=== BATCH END job ===\n")
            (synth / "netlist/top.mapped.v").write_text("module top; endmodule")
            result = subprocess.run(
                [sys.executable, CS / "classify_cs.py", job], text=True, capture_output=True,
            )
            self.assertEqual(result.returncode, 1)
            self.assertIn("Synthesis: SUCCESS", result.stdout)
            self.assertIn("Reports: MISSING", result.stdout)
            self.assertIn("Timing: UNKNOWN", result.stdout)

    def test_precise_timing_and_counts(self):
        no_viol = "No. of Violating Paths: 0.00\nNo. of Hold Violations: 0.00\n"
        self.assertEqual(timing_status("max=0.0001\nmin=0.0001", no_viol)[0], "MET")
        self.assertEqual(timing_status("max=-0.00000001\nmin=0.1", no_viol)[0], "VIOLATED")
        self.assertEqual(timing_status("max=0.1\nmin=-0.00000001", no_viol)[0], "VIOLATED")
        self.assertEqual(timing_status("max=0\nmin=0", no_viol.replace("0.00", "1.00", 1))[0], "VIOLATED")
        self.assertEqual(timing_status("max=0.1", no_viol)[0], "UNKNOWN")
        self.assertEqual(timing_status("max=0.1\nmin=0.1", "")[0], "UNKNOWN")

    def test_drc_and_functional_failure_are_independent(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "violators_max_fanout").write_text("pin 4 5 -1 (VIOLATED)\n")
            (root / "violators_max_transition").write_text("Report : constraint\nNo violations\n")
            self.assertEqual(electrical_status(root), {
                "max_capacitance": "UNKNOWN", "max_transition": "CLEAR", "max_fanout": "VIOLATED",
            })
            eq = root / "eq"
            job = root / "job"
            manifest = "VARIANT=nwb\nOPTS=ABCE\nPE_COUNT=16\nGIT_HEAD=abc\nRTL_SIM=verilator\n"
            for snapshot in (eq / "src", job):
                rtl = snapshot / "unoptimized_verilog/logical"
                rtl.mkdir(parents=True)
                (snapshot / "manifest.txt").write_text(manifest)
                for file in ("buffer.sv", "controller.sv", "instruction_memory.sv", "top.sv"):
                    (rtl / file).write_text(file)
            self.assertEqual(equivalence_status(job, eq), "INCOMPLETE")
            (eq / "int8.log").write_text("Test FAILED")
            self.assertEqual(equivalence_status(job, eq), "FAILED")
            for n in (8, 16, 32):
                (eq / f"int{n}.log").write_text("Test PASSED")
            self.assertEqual(equivalence_status(job, eq), "PASS_VERILATOR")
            (eq / "src/manifest.txt").write_text(manifest.replace("ABCE", "ABC"))
            self.assertEqual(equivalence_status(job, eq), "MISMATCHED")


if __name__ == "__main__":
    unittest.main()
