#!/usr/bin/env bash

# Define scratch directory by expanding snakemake param value:
export TMPDIR=$(envsubst <<< ${snakemake_params[scratch]})
echo "Temporary working directory: $TMPDIR"


INH5=$(readlink -e ${snakemake_input[raw_h5]})
echo $INH5
OUTDIR=$(dirname $(readlink -m ${snakemake_output[filtered]}))


# Work in temporary dir
cd $TMPDIR || exit 1

echo in directory $PWD
echo $(ls -la "$PWD")

# # Build command from snakemake input and output
# CMD=(apptainer exec ${snakemake_params[cellbender_sif]} cellbender remove-background \
#     --cuda \
#     --input $INH5 \
#     --output output.h5)

# Build command from snakemake input and output
CMD=(cellbender remove-background \
    --cuda \
    --input $INH5 \
    --output output.h5)

# Print command to terminal for log
echo ${CMD[@]}

# Run command
${CMD[@]}

# Copy outputs to permanent storage
OUT_FILES=(
output_report.html
output.h5
output_filtered.h5
output_cell_barcodes.csv
output.log
output_metrics.csv
)

mv ${OUT_FILES[@]} $OUTDIR/

