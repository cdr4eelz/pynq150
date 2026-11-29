# run_baremetal.tcl - JTAG-boot the PYNQ-Z2 and run the bare-metal ARM console/autograder on core 0.
#   xsct run_baremetal.tcl [--autorun] [--wait SECS] [bitfile [ps7_init.tcl [elf]]]
# 18_harness: default bitstream ../../build/harness (perf ID 0x18FE0001, harness on GP0). Same bring-up as ../16_wr_bursts/jtag_boot.tcl (cable 1234-tulA / xc7z020 only, never the XUPV5):
#   rst -system, ps7_init (MIO, PLLs, DDR, FCLK0=100 / FCLK1=50 MHz), fpga -file, ps7_post_config,
# then: dow arm/grader.elf, con. Core 0 keeps running when xsct exits; the console is on PS UART0.
#   --autorun  run the `grade` table at boot (18: no host kick; the harness STARTs the MIPS)
#   --wait N   poll the DDR log block up to N seconds (default 0: just start the app and leave)
# The log block (ARM DDR 0x00F00000) mirrors everything the app prints, so no serial port is needed here.
set dir  [file dirname [file normalize [info script]]]
set autorun 0; set wait 0; set pos {}
for {set i 0} {$i < [llength $argv]} {incr i} {
    set a [lindex $argv $i]
    if {$a eq "--autorun"} { set autorun 1 } elseif {$a eq "--wait"} { incr i; set wait [lindex $argv $i] } else { lappend pos $a }
}
set bld  [file normalize [file join $dir .. .. build harness]]
set bit  [expr {[llength $pos] > 0 ? [lindex $pos 0] : "$bld/harness.bit"}]
set init [expr {[llength $pos] > 1 ? [lindex $pos 1] : "$bld/ps7_init.tcl"}]
set elf  [expr {[llength $pos] > 2 ? [lindex $pos 2] : "$dir/arm/grader.elf"}]
set CABLE {*1234-tulA*}
set LOG 0x00F00000

connect -url tcp:localhost:3121
proc pick {pat} {
    targets -set -nocase -filter "jtag_cable_name =~ \"$::CABLE\" && name =~ \"$pat\""
}
pick {APU*}
puts "rst -system"; rst -system; after 1500
pick {*Cortex-A9*#0}
catch {stop}
source $init
puts "ps7_init"; ps7_init
puts "fpga $bit"; fpga -file $bit
pick {*Cortex-A9*#0}
puts "ps7_post_config"; ps7_post_config
foreach {n a} {FPGA0_CLK_CTRL 0xF8000170 FPGA1_CLK_CTRL 0xF8000180 FPGA_RST_CTRL 0xF8000240 LVL_SHFTR_EN 0xF8000900} {
    puts [format "%-15s %s" $n [format 0x%08x [mrd -value $a]]]
}
# clear the log block header, optionally request autorun, download and start the app
mwr -force $LOG 0 8
mwr -force [expr {$LOG + 0x14}] [expr {$autorun ? 0xA0702010 : 0}]
puts "dow $elf"; dow $elf
puts "con"; con
puts "ARM_STARTED"

proc logbytes {n} {
    set s ""
    if {$n <= 0} { return $s }
    set nw [expr {($n + 3) / 4}]
    set ws [mrd -force -value [expr {$::LOG + 0x40}] $nw]
    foreach w $ws { for {set b 0} {$b < 4} {incr b} { append s [format %c [expr {($w >> (8*$b)) & 0xFF}]] } }
    return [string range $s 0 [expr {$n - 1}]]
}
set shown 0
set t0 [clock seconds]
while {$wait > 0 && [clock seconds] - $t0 < $wait} {
    after 1000
    if {[catch {set len [mrd -force -value [expr {$LOG + 0x10}]]; set st [mrd -force -value [expr {$LOG + 4}]]} e]} { continue }
    if {$len > $shown} {
        set txt [logbytes $len]
        puts -nonewline [string range $txt $shown end]; flush stdout
        set shown $len
    }
    if {$st != 0} { puts "\nLOG_STATE=0x[format %x $st] pass=[mrd -force -value [expr {$LOG + 8}]] fail=[mrd -force -value [expr {$LOG + 12}]]"; break }
}
puts "\nRUN_BAREMETAL_DONE"
