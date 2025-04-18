echo "Comparing ground truth outputs to new processor"
cd ~/EECS470/p4-w25.group18
# This only runs *.s files. How could you add *.c files?
for source_file in programs/*.s programs/*.c; do
	if [[ "$source_file" = "programs/crt.s" || "$source_file" == "programs/test_1.s" || "$source_file" == "programs/test_2.s" || "$source_file" == "programs/test_3.s" || "$source_file" == "programs/hw4.s" || "$source_file" == "programs/test4.s" ]];
	then
		continue 
	fi
    program=$(echo "$source_file" | cut -d '.' -f1 | cut -d '/' -f 2)
    echo "Running $program"
    make "$program.out"

    echo "Comparing writeback output for $program"
    if diff "output/$program.wb" "../p3-w25.xuboyu/output/$program.wb";
        then
        echo -e "\e[32mWb output for $program matches\e[0m"
        wb_result="Passed"
    else
        echo -e "\e[31mWb output for $program does not match\e[0m"
        wb_result="Failed"
    fi

    echo "Comparing memory output for $program"
    if grep '^@@@' "output/$program.out" | diff - <(grep '^@@@' "../p3-w25.xuboyu/output/$program.out");
        then
        echo -e "\e[32mOut for $program matches\e[0m"
        out_result="Passed"
    else
        echo -e "\e[31mOut for $program does not match\e[0m"
        out_result="Failed"
    fi

    echo "Printing Final Result"
    if [ "$wb_result" = "Passed" ] && [ "$out_result" = "Passed" ]; then
        echo -e "\e[32m$program test: Passed\e[0m"
    else
        echo -e "\e[31m$program test: Failed\e[0m"
        break
    fi
done

echo -e "\e[32mPass All Tests\e[0m"
