quit -sim
vlib work
vcom -2008 types_pkg.vhdl tb_modelo_pkg.vhdl componentes.vhdl preditor_bc.vhdl preditor_bo.vhdl preditor_intra.vhdl
vcom -2008 tb_preditor_bc.vhdl tb_preditor_bo.vhdl tb_preditor_intra.vhdl

foreach tb {tb_preditor_bc tb_preditor_bo tb_preditor_intra} {
    echo "================ $tb ================"
    vsim -voptargs=+acc -wlf $tb.wlf work.$tb
    log -r /*
    run -all
    quit -sim
}

# abre a waveform gravada do toplevel
vsim -view tb_preditor_intra.wlf
add wave -r /*
wave zoom full