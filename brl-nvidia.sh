#!/bin/bash

prepareEnv() {
	case $SUDO_USER in
		"")
			if [[ $DOAS_USER != "" ]]; then user=$DOAS_USER; else echo "Using either sudo or doas is requiered."; exit 2; fi
			;;
		*)
			user=$SUDO_USER
			;;
	esac
	if [[ ! -e /home/$user/.config/brl-nvidia/config ]] || [[ $(cat /home/$user/.config/brl-nvidia/config) == "" ]]; then
		if [[ ! -e /home/$user/.config/brl-nvidia/ ]]; then runuser -l $user -s /bin/bash -c -- 'mkdir ~/.config/brl-nvidia/'; fi
		stratList=()
		for stratum in $(brl list); do
			stratList+=("$stratum")
		done
		echo -e "Which \e[35mstratum\e[0m is providing the in-use kernel?"
		for (( i=0;i<${#stratList[@]}; i++ )); do
			echo -e "$(($i+1)). \e[35m${stratList[i]}\e[0m"
		done
		usrInput=999
		while (( $usrInput<1 || $usrInput>${#stratList[@]} )); do
			read -p "Number : " usrInput
			usrInput=$(( usrInput ))
		done
		echo ${stratList[$(($usrInput-1))]} >> /home/$user/.config/brl-nvidia/config
	fi
	
	export kernelStratum=$(runuser -l $user -s /bin/bash -c -- 'cat ~/.config/brl-nvidia/config')
	export dlDir="/home/$user/.cache"
	if [[ $(modinfo -F version nvidia 1>/dev/null; echo $?) != 0 ]]; then
		echo -e "\e[36mFalling back to KMD version detection through filesystem discovery method\e[0m"
		export KMDVersion=$(modinfo -F version $(find /usr/lib/modules -name "nvidia.ko*" | sort -V | tail -n 1)) # Fix an edge case in which the user would attempts an operation that requires to determine the kernel module's version after a kernel upgrade, without a reboot, modinfo -F nvidia would return that the NVIDIA module wasn't found since it's searching under /usr/lib/modules/kernel/<old-kernel-version>, so instead we're searching the module with a simple find. Though, this method is unreliable if multiple kernels are installed, as we're just picking the most recent one. If anyone has a better solution, feel free to contribute !
	else
		export KMDVersion=$(modinfo -F version nvidia)
	fi
}

checkRoot() {
	if [ $(id -u) != 0 ]; then echo "This operation requires root."; exit 1; fi
}

downloadDrivers() {
	if [[ ! -e "$dlDir/brl-nvidia/nvidia-$KMDVersion.run" ]] || [[ $1 == "force" ]]; then
		if [[ ! -e "$dlDir/brl-nvidia" ]]; then
			mkdir $dlDir/brl-nvidia
		fi
		curl -f https://us.download.nvidia.com/XFree86/Linux-x86_64/$KMDVersion/NVIDIA-Linux-x86_64-$KMDVersion.run -o $dlDir/brl-nvidia/nvidia-$KMDVersion.run
	fi
}

integrityCheck() {
	if [[ $? == 2 ]]; then
		echo "Re-downloading the drivers..."
		downloadDrivers force
		installDrivers $1
	fi
}

installDrivers() {
	prepareEnv
	downloadDrivers
	case $1 in
	 "all")
	 	for stratum in $(brl list); do
	 		if [[ $stratum != $kernelStratum ]] && [[ $stratum != "bedrock" ]] && [[ $stratum != "bpt" ]]; then
	 			echo -e "\e[36mProceeding with \e[35m$stratum\e[0m"
	 			strat -r $stratum sh $dlDir/brl-nvidia/nvidia-$KMDVersion.run --no-kernel-modules -q --ui=none --no-x-check
	 		fi
	 		integrityCheck $2
	 	done
 		echo -e "\e[36mDone\e[0m"
	 	;;
	 "")
		echo "A stratum must be specified."
		;;
	 *)
	 	strat -r $1 sh $dlDir/brl-nvidia/nvidia-$KMDVersion.run --no-kernel-modules -q --ui=none --no-x-check
	 	integrityCheck $2
 		echo -e "\e[36mDone\e[0m"
	 	;;
	esac
}

removeDrivers() {
	prepareEnv
	case $1 in
	 "all")
		for stratum in $(brl list); do
			if [[ $stratum != $kernelStratum ]] && [[ $stratum != "bedrock" ]] && [[ $stratum != "bpt" ]]; then
				echo -e "\e[36mProceeding with \e[35m$stratum\e[0m"
				strat -r $stratum nvidia-uninstall -q --ui=none
			fi
		done
 		echo -e "\e[36mDone\e[0m"
		;;
	 "")
		echo "A stratum must be specified."
		;;
	 *)
		strat -r $1 nvidia-uninstall -q --ui=none
 		echo -e "\e[36mDone\e[0m"
		;;
	esac
}

syncDrivers() {
	prepareEnv
	downloadDrivers
	for stratum in $(brl list); do
		if [[ $stratum != $kernelStratum ]] && [[ $stratum != "bedrock" ]] && [[ $stratum != "bpt" ]] && { [[ $(strat $stratum nvidia-smi 2>/dev/null; echo $?) == 18 ]] || { [[ $(strat $stratum nvidia-smi --query-gpu=driver_version --format=noheader 2>/dev/null) != $KMDVersion ]] && [[ $(strat $stratum nvidia-smi 2>/dev/null; echo $?) == 0 ]] } }; then
			echo -e "\e[36mProceeding with\e[36m \e[35m$stratum\e[0m"
			strat -r $stratum sh $dlDir/brl-nvidia/nvidia-$KMDVersion.run --no-kernel-modules -q --ui=none --no-x-check
		else
			echo -e "\e[36mSkipping\e[36m \e[35m$stratum\e[0m"
		fi
		integrityCheck $stratum
	done
}

pmHook() {
	prepareEnv
	case $(echo $kernelStratum) in
	 "arch"|"artix"|"cachyos")
	 	curl -f https://raw.githubusercontent.com/Susheate/brl-nvidia/refs/heads/main/pm-hooks/ALPM%20zz-brl-nvidia-update.hook -o zz-brl-nvidia-update.hook
	 	mv -f zz-brl-nvidia-update.hook /bedrock/strata/$kernelStratum/usr/share/libalpm/hooks/
	 	echo -e "\e[36mDone\e[0m"
	 ;;
	esac
}


case $1 in
 "install")
 	checkRoot
	targetedStratum=$2
 	installDrivers $targetedStratum
 	;;
 "remove")
 	checkRoot
	targetedStratum=$2
 	removeDrivers $targetedStratum
 	;;
 "sync")
 	checkRoot
	targetedStratum=$2
 	syncDrivers
 	echo -e "\e[36mDone\e[0m"
 	;;
 "install-brl-nvidia")
 	checkRoot
	prepareEnv
 	mv -f $0 /bedrock/strata/$kernelStratum/bin/brl-nvidia
 	chmod +x /bedrock/strata/$kernelStratum/bin/brl-nvidia
 	echo -e "\e[36mDone\e[0m"
 	;;
 "hook-pm")
	checkRoot
	pmHook
	;;
 "update")
 	checkRoot
	prepareEnv
 	curl -f https://raw.githubusercontent.com/Susheate/brl-nvidia/refs/heads/main/brl-nvidia.sh -o $dlDir/brl-nvidia/brl-nvidia.sh
 	mv -f $dlDir/brl-nvidia/brl-nvidia.sh /bedrock/strata/$kernelStratum/bin/brl-nvidia
 	chmod +x /bedrock/strata/$kernelStratum/bin/brl-nvidia
 	echo -e "\e[36mDone\e[0m"
 	;;
 "--help"|*)
         echo -e "install \e[35mstratum\e[0m\n     Install NVIDIA userpace drivers in the selected stratum.\n\nremove \e[35mstratum\e[0m\n     Remove NVIDIA userpace drivers from the selected stratum.\n\nsync\n     Update NVIDIA drivers in strata providing the NVIDIA userpace drivers, syncing them to the same version as the NVIDIA kernel driver's.\n\ninstall-brl-nvidia\n     Copies the script into the binaries directory of the stratum providing the kernel.\n\nupdate\n     Updates brl-nvidia."
         ;;
esac
