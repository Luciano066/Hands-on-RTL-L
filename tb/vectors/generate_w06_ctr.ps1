# Independent AES-ECB primitive from .NET. Emits ciphertext blocks for the
# MiniSoC-specific IV XOR counter construction, not the SP 800-38A CTR mode.
$ErrorActionPreference = 'Stop'

function ConvertFrom-Hex([string] $Hex) {
    [byte[]] $bytes = for ($i = 0; $i -lt $Hex.Length; $i += 2) {
        [Convert]::ToByte($Hex.Substring($i, 2), 16)
    }
    return ,$bytes
}

$plaintext = @(
    '6bc1bee22e409f96e93d7e117393172a',
    'ae2d8a571e03ac9c9eb76fac45af8e51',
    '30c81c46a35ce411e5fbc1191a0a52ef',
    'f69f2445df4f9b17ad2b417be66c3710'
)
$cases = @(
    @{
        Key = '000102030405060708090a0b0c0d0e0f'
        IV = 'deadbeef00112233445566778899aabb'
        Counters = @('fffffffffffffffe', 'ffffffffffffffff', '0000000000000000', '0000000000000001')
    },
    @{
        Key = '2b7e151628aed2a6abf7158809cf4f3c'
        IV = 'fedcba98765432100123456789abcdef'
        Counters = @('0000000affffffff', '0000000b00000000')
    }
)

$aes = [System.Security.Cryptography.Aes]::Create()
try {
    $aes.Mode = [System.Security.Cryptography.CipherMode]::ECB
    $aes.Padding = [System.Security.Cryptography.PaddingMode]::None
    foreach ($case in $cases) {
        $aes.Key = ConvertFrom-Hex $case.Key
        $iv = ConvertFrom-Hex $case.IV
        $encryptor = $aes.CreateEncryptor()
        try {
            for ($block = 0; $block -lt $case.Counters.Count; $block++) {
                $counter = ConvertFrom-Hex ('0000000000000000' + $case.Counters[$block])
                $payloadBytes = ConvertFrom-Hex $plaintext[$block]
                [byte[]] $counterBlock = for ($i = 0; $i -lt 16; $i++) {
                    $iv[$i] -bxor $counter[$i]
                }
                $stream = $encryptor.TransformFinalBlock($counterBlock, 0, 16)
                for ($i = 0; $i -lt 16; $i++) {
                    $stream[$i] = $stream[$i] -bxor $payloadBytes[$i]
                }
                [BitConverter]::ToString($stream).Replace('-', '').ToLowerInvariant()
            }
        } finally {
            $encryptor.Dispose()
        }
    }
} finally {
    $aes.Dispose()
}
