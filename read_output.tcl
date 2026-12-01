proc read_output {mem_file base nrows ncols {axi_name hw_axi_1}} {
    set axi [get_hw_axis $axi_name]
    set fh [open $mem_file w]
    for {set addr $base} {$addr < $base + $nrows * $ncols} {incr addr 4} {
        create_hw_axi_txn rd $axi -type read -address [format %08X $addr] -len 1
        run_hw_axi -quiet [get_hw_axi_txns rd]
        scan [string map {_ ""} [get_property DATA [get_hw_axi_txns rd]]] %x word
        delete_hw_axi_txn [get_hw_axi_txns rd]
        for {set b 0} {$b < 4} {incr b} {
            puts $fh [format %02x [expr {($word >> (8 * $b)) & 0xFF}]]
        }
    }
    close $fh
}