SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _ProcBankAccounts
   Düzeltilen SQL injection noktası:
     @DBName : dinamik SQL'e 16 yerde HAM olarak ekleniyordu ('+@DBNameQ+'). "TShop SELECT ... / DELETE ..." gibi
               bir değerle araya ek komut sokulabiliyordu. Artık köşeli parantez ve boşluklar
               temizlenip QUOTENAME ile ekleniyor (@DBNameQ). Normal DB adlarında üretilen SQL ve sonuç aynı.
   @CurrencyID INT olduğu için CAST ile eklenmesi güvenli.
   Dönen kolonlar ve sonuç kümesi değiştirilmedi.
   ================================================================================================== */
ALTER PROC [dbo].[_ProcBankAccounts]
@DBName				SYSNAME,
@Trantype			INT,
@CurrencyID			INT
AS
/* GEREKSİZ: @ShopproMain hesaplanıyor ama hiç kullanılmıyor; sorguda ana DB adı sabit "_TestShopproMain" yazılı.
   Canlıda ana DB adı farklıysa sorgu yanlış DB'ye gider. Davranış bozulmasın diye değiştirilmedi. */
DECLARE @ShopproMain nvarchar(100)
set @ShopproMain=(SELECT db_name())

/* [SQLi] Güvenli DB adı: boşluk ve köşeli parantez temizlenip QUOTENAME ile sarılıyor. */
DECLARE @DBNameBare NVARCHAR(256) = LTRIM(RTRIM(@DBName))
IF @DBNameBare LIKE N'[[]%]' SET @DBNameBare = REPLACE(SUBSTRING(@DBNameBare,2,LEN(@DBNameBare)-2),N']]',N']')
DECLARE @DBNameQ NVARCHAR(300) = QUOTENAME(@DBNameBare)

/* TranType 1 : Aktif ve silinmemiş banka hesaplarını banka bilgisi (ad, logo, URL) ve para birimiyle listeler.
   @CurrencyID <> 0 ise sadece o para birimindeki hesaplar döner; 0 veya NULL ise hepsi.
   CustomerGroupID başına ve sonuna virgül eklenerek döner (",1,2," biçiminde arama için). */
IF @Trantype=1
BEGIN
	DECLARE @SQL1 NVARCHAR(MAX)
	SET @SQL1 =
	'SELECT '+@DBNameQ+'.dbo.BankAccount.ID AS BankAccountID, '+@DBNameQ+'.dbo.BankAccount.BankID,'',''+'+@DBNameQ+'.dbo.BankAccount.CustomerGroupID+'','' as CustomerGroupID,_TestShopproMain.dbo.Bank.BankUrl, _TestShopproMain.dbo.Bank.BankName, '+@DBNameQ+'.dbo.BankAccount.AccountName,
	'+@DBNameQ+'.dbo.BankAccount.BranchCode, '+@DBNameQ+'.dbo.BankAccount.AccountNo, '+@DBNameQ+'.dbo.BankAccount.IBanNo,_TestShopproMain.dbo.Bank.BankLogo, '+@DBNameQ+'.dbo.Currency.CurrencyID, '+@DBNameQ+'.dbo.Currency.CurrencyToken,_TestShopproMain.dbo.Bank.CreditCardLogo,'+@DBNameQ+'.dbo.BankAccount.Description, '+@DBNameQ+'.dbo.BankAccount.ShowDefault
	FROM '+@DBNameQ+'.dbo.BankAccount
	INNER JOIN _TestShopproMain.dbo.Bank ON '+@DBNameQ+'.dbo.BankAccount.BankID=Bank.BankID
	INNER JOIN '+@DBNameQ+'.dbo.Currency ON Currency.CurrencyID = ' +@DBNameQ+'.dbo.BankAccount.CurrencyID
	WHERE   _TestShopproMain.dbo.Bank.Deleted=0 AND BankAccount.Active=1 AND BankAccount.Deleted=0'
	IF (@CurrencyID <>0)
	BEGIN
SET @SQL1 += ' AND Currency.CurrencyID='+CAST(@CurrencyID AS NVARCHAR)
	END




EXEC SP_EXECUTESQL @SQL1

/* GEREKSİZ: Eski hata ayıklama satırları (yorumdaydı), çalışmıyor:
if (@DBName = 'work1')
SELECT @SQL1 */
END
GO
