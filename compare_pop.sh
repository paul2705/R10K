echo "Comparing ground truth outputs from original processor" 

#cd p3-w25.popcorna

# This iterates through *.s and *.c files.
for source_file in programs/*.s programs/*.c; do 
	if [[ "$source_file" = "programs/crt.s" || "$source_file" == "programs/test_1.s" || "$source_file" == "programs/test_2.s" || "$source_file" == "programs/test_3.s"  ]];
#	if [ "$source_file" = "programs/crt.s" ]
	then
		continue 
	fi
	program=$(echo "$source_file" | cut -d '.' -f1 | cut -d '/' -f 2) 
	
	echo "Running $program"
	
	make $program.out

	echo "Comparing writeback output for $program" 

	DIFF_1=$(diff ../p3-w25/p3-w25.popcorna/output/$program.wb output/$program.wb)
	
	echo "Comparing memory output for $program" 

	DIFF_2=$(diff <(grep -P "^@@@" output/$program.out) <(grep -P "^@@@" ../p3-w25/p3-w25.popcorna/output/$program.out))
	
	if [[ -z "$DIFF_1" && -z "$DIFF_2" ]]; then
		echo "@@@ Passed"
		cat  "output/${program}.cpi" | head -n 1
		echo "====================================="
	else
		echo "Failed"
		echo "$DIFF_1" | head -c 100
		echo "$DIFF_2" | head -c 100
		echo ""
		echo "====================================="
#exit
	fi
#echo "Printing Passed or Failed"

done
