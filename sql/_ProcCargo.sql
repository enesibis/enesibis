SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _ProcCargo
   Düzeltilen SQL injection noktası:
     @DBName : "use" komutunda (3 yer) ve ShippingCalculationType sorgusundaki "FROM" kısmında HAM ekleniyordu;
               boşluklu bir değerle araya komut sokulabiliyordu. Artık köşeli parantez/boşluk temizlenip
               QUOTENAME ile ekleniyor (@DBNameQ). Özel firma kontrolleri (@DBName='work1' vb.) aynen duruyor.
   Diğer tüm parametreler sayısal tipte (INT, FLOAT, DECIMAL, UNIQUEIDENTIFIER); CAST ile metne eklenmeleri güvenli.
   Dönen kolonlar ve sonuç kümeleri değiştirilmedi.
   GEREKSİZ: @PriceBy, @LanguageCode, @ParameterOrderS parametreleri kullanılmıyor (@ParameterOrderS sadece
             yorum satırlarında geçiyor). Uygulama gönderdiği için imzadan çıkarılmadı.
   NOT: @CurrencyID ve @PlatformID NVARCHAR(2)'ye çevriliyor; 100 ve üzeri değerlerde "Arithmetic overflow" hatası
        alınır. Davranış korunmak için değiştirilmedi.
   NOT: Özel desi/bölge hesabı yapılan firmalar DB adıyla koda gömülü (work1, b2bhizlikartus, b2bavrupaforklift,
        b2bkocaeller, b2byolhanendustri, b2bolusum). Yeni firma için kod değişikliği gerekir; parametreye taşınmalı.
   ================================================================================================== */
ALTER PROC [dbo].[_ProcCargo]
@DBName				SYSNAME,
@Trantype			INT,
@CountryID			INT=Null,
@CityID				INT=Null,
@Desi				FLOAT=Null,
@DimensionalWeight	FLOAT=Null,
@PriceBy			NVARCHAR(50)=Null,
@LanguageCode		VARCHAR(3)='TR',
@PlatformID				INT=0,
@ShippingCompanyID INT=NULL,
@Price				DECIMAL(18,2)=0,
@CurrencyID		INT=1,
@AddressID INT=Null,
@CustomerID					UNIQUEIDENTIFIER=null
,@ParameterOrderS BIGINT = 0
AS
/* Kargolarý fiyatlarýyla getir. */
DECLARE @SQL1 NVARCHAR(MAX)
DECLARE @SQL2 NVARCHAR(MAX) 

/* [SQLi] Güvenli DB adı: boşluk ve köşeli parantez temizlenip QUOTENAME ile sarılıyor. */
DECLARE @DBNameBare NVARCHAR(256) = LTRIM(RTRIM(@DBName))
IF @DBNameBare LIKE N'[[]%]' SET @DBNameBare = REPLACE(SUBSTRING(@DBNameBare,2,LEN(@DBNameBare)-2),N']]',N']')
DECLARE @DBNameQ NVARCHAR(300) = QUOTENAME(@DBNameBare)


/* TranType 1 : Sepetteki ürünlere göre kargo firmalarını kargo ücretiyle listeler.
   - @CustomerID ve @AddressID doluysa sepet desisi hesaplanır (özel firmalarda bölge/desi tablosundan,
     diğerlerinde ülke + ürün desisine göre). Biri boşsa desi ücreti 0 kabul edilir.
   - Sepet tutarı (@Price) firmanın ücretsiz kargo limitini geçiyorsa ücret 0 döner.
   - Tutarlar @CurrencyID para birimine çevrilir, KDV (TaxRatio) eklenir.
   NOT: Aşağıdaki "IF not @CustomerID ... is null" satırı, altındaki IF/ELSE bloğunun TAMAMINI kapsıyor.
   NOT: Özel firmalarda @AddressID NULL ise SQL metni NULL olur ve hiçbir şey dönmez. */
IF @Trantype=1

BEGIN


	SET @SQL1 = 'use ' + @DBNameQ +  
	'
	DECLARE @Saleprice decimal(18,6),@CurrencyToken   NVARCHAR(5)
			SELECT @Saleprice=saleprice,@CurrencyToken=CurrencyToken from Currency  where CurrencyID='+CAST(isnull(@CurrencyID,1) AS NVARCHAR(2))+'

			
	declare @DesiPrice decimal (18,2)
	
	'
	SET @SQL1 += '
	    declare @ShippingCostTotal decimal(18,2)=0
	'
/* GEREKSİZ (eski kod, yorumdaydı, çalışmıyor):
	select  ISNULL(Price,0)   from ShippingPrice where  CityID=(select CityID from CustomerAddress where CustomerAddressID=' + CAST(@AddressID AS NVARCHAR(50)) + ')   and 		(select sum (ISNULL(cartdetail.quantity*product.ProductDesi,0)) from cartdetail
	inner join product on Product.ProductID=cartdetail.ProductID where CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''') BETWEEN MinDesi AND MaxDesi
*/

IF not CAST(@CustomerID AS NVARCHAR(50)) is null and not CAST(@AddressID AS NVARCHAR(50)) is null

/* ülke, il, ilçe bazlı desi hesaplama => ismail 71225 */
IF @DBName='work1' or @DBName='b2bhizlikartus' or @DBName='b2bavrupaforklift' or @DBName='b2bkocaeller' or @DBName='b2byolhanendustri' or @DBName='b2bolusum'
/*or (@ParameterOrderS & power(CONVERT(BIGINT, 2), 54) = power(CONVERT(BIGINT, 2), 54))*/
BEGIN
	DECLARE @shippingCalculationTypeID INT;
	DECLARE @SQLSCT NVARCHAR(MAX);

	SET @SQLSCT = '
		SELECT @out = ShippingCalculationTypeID
		FROM ' + @DBNameQ + '.dbo.ShippingCompany
		WHERE ID = ' + CAST(@ShippingCompanyID AS NVARCHAR(10)) + '
	';

	EXEC sp_executesql 
		  @SQLSCT,
		  N'@out INT OUTPUT',
		  @out = @shippingCalculationTypeID OUTPUT;

/* GEREKSİZ (eski desi hesabı, yorumdaydı, çalışmıyor):
  	 önceki
	IF @shippingCalculationTypeID = 1 : hesap tipi desiye göreyse desi hesabına gir
	SET @SQL1 += '
		SELECT @DesiPrice = SUM(ISNULL(TBL.price, 0))
		FROM
		(
			SELECT				
				(
					SELECT TOP 1 
						ISNULL(SP.Price, 0)
					FROM ShippingPrice SP
					INNER JOIN Region R
						ON R.ID = SP.RegionID
					INNER JOIN CustomerAddress CA
						ON CA.CustomerAddressID = ' + CAST(@AddressID AS NVARCHAR(50)) + '
					WHERE 
						(
							(R.ByCountry = 0 AND SP.CountryID = CA.CountryID)
							OR
							(R.ByCountry = 1 AND SP.CityID   = CA.CityID)
							OR
							(R.ByCountry = 2 AND SP.CountyID = CA.CountyID)
						)
						AND cartdetail.quantity * ISNULL(product.ProductDesi, 1) BETWEEN SP.MinDesi AND SP.MaxDesi
						AND SP.ShippingCompanyID = ' + CAST(@ShippingCompanyID AS NVARCHAR(50)) + '
				) AS price
			FROM cartdetail
			INNER JOIN product 
				ON product.ProductID = cartdetail.ProductID
			WHERE 
				CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
				AND CartType = 0
				AND (cartdetail.Active is null or cartdetail.Active = 1)
		) AS TBL
	';
*/
	
	IF @shippingCalculationTypeID = 1 /* hesap tipi desiye göreyse desi hesabına gir */
	SET @SQL1 += '
		declare @TotalDesi decimal (18,2)
		SELECT 
			@TotalDesi = SUM(
				cartdetail.Quantity * ISNULL(product.ProductDesi, 1)
			)
		FROM cartdetail
		INNER JOIN product 
			ON product.ProductID = cartdetail.ProductID
		WHERE 
			CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
			AND CartType = 0
			AND (cartdetail.Active IS NULL OR cartdetail.Active = 1);

		SELECT 
			TOP 1
			@DesiPrice = ISNULL(SP.Price, 0)
			FROM ShippingPrice SP
			INNER JOIN Region R
				ON R.ID = SP.RegionID
			INNER JOIN CustomerAddress CA
				ON CA.CustomerAddressID = ' + CAST(@AddressID AS NVARCHAR(50)) + '
			WHERE 
				(
					(R.ByCountry = 0 AND SP.CountryID = CA.CountryID)
					OR
					(R.ByCountry = 1 AND SP.CityID   = CA.CityID)
					OR
					(R.ByCountry = 2 AND SP.CountyID = CA.CountyID)
				)
			AND @TotalDesi BETWEEN SP.MinDesi AND SP.MaxDesi
			AND SP.ShippingCompanyID = ' + CAST(@ShippingCompanyID AS NVARCHAR(50)) + '	
	';	
	
	IF (@DBName = 'work1'/* or @DBName='b2btiryakilerotomotiv'*/) /* and @shippingCalculationTypeID <> 3 : ürün bazlı shippingCost (ürün sabit kargo ücreti) toplamı hesaplanıyor. bedava kargo değilse hesapla. */
	SET @SQL1 += '
		SELECT 
			@ShippingCostTotal = SUM(
				cartdetail.Quantity * ISNULL(product.ShippingCost, 0)
			)
		FROM cartdetail
		INNER JOIN product 
			ON product.ProductID = cartdetail.ProductID
		WHERE 
			CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
			AND CartType = 0
			AND (cartdetail.Active IS NULL OR cartdetail.Active = 1);
	'
END

ELSE
BEGIN
	SET @SQL1 += '
	SELECT @DesiPrice=SUM(ISNULL(TBL.price,0)) FROM 
	(SELECT	 (cartdetail.quantity * (SELECT	  ISNULL(Price, 0)	FROM ShippingPrice	WHERE CountryID = (SELECT	  CountryID
	FROM CustomerAddress WHERE CustomerAddressID = ' + CAST(@AddressID AS NVARCHAR(50)) + ') AND (ISNULL(product.ProductDesi, 1)) BETWEEN MinDesi AND MaxDesi)) as price
	FROM cartdetail INNER JOIN product ON Product.ProductID = cartdetail.ProductID WHERE CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''') TBL
'
END


SET @SQL1 += '
	SELECT DISTINCT ShippingCompany.SortNo,ShippingCompany.ID, ShippingCompany.Name as ShippingCompany,ISNULL(FreeShippingMinPrice,0) * cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1) as FreeShippingMinPrice,
	IsWarehousePickup,
Case ISNULL(ShippingCalculationTypeID,1)
  when 1 then
     IIF('+CAST(@Price AS NVARCHAR)+'>=ISNULL(FreeShippingMinPrice,0)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1)  and ISNULL(FreeShippingMinPrice,0)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1)  <>0,0,cast((isnull(@DesiPrice,0) + isnull(@ShippingCostTotal,0))* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1) *(1+ isnull(TaxRatio ,0)/100) as decimal (18,2)))
  else
    IIF('+CAST(@Price AS NVARCHAR)+'>=ISNULL(FreeShippingMinPrice,0)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1)  and ISNULL(FreeShippingMinPrice,0)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1)  <>0,0,cast((isnull(FixedPrice,0) + isnull(@ShippingCostTotal,0))* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1) *(1+ isnull(TaxRatio ,0)/100) as decimal (18,2)))

  End AS ShippingPrice,@CurrencyToken  as CurrencyToken
			FROM            .dbo.ShippingCompany (NOLOCK) 
			inner join Currency (NOLOCK) on ShippingCompany.CurrencyID=Currency.CurrencyID
			where   ShippingCompany.Active=1
			'
			if @DBName='work1' or @DBName='b2bhizlikartus' or @DBName='b2bavrupaforklift' or @DBName='b2bkocaeller' or @DBName='b2byolhanendustri' or @DBName='b2bolusum'
			/*or (@ParameterOrderS & power(CONVERT(BIGINT, 2), 54) = power(CONVERT(BIGINT, 2), 54))*/
			SET @SQL1 += '
			AND ShippingCompany.ID in (
					SELECT 
					DISTINCT SC.ID
					FROM ShippingCompany SC
					LEFT JOIN ShippingPrice SP 
						ON SP.ShippingCompanyID = SC.ID
					LEFT JOIN Region R
						ON R.ID = SP.RegionID
					LEFT JOIN CustomerAddress CA
						ON CA.CustomerAddressID = ' + CAST(@AddressID AS NVARCHAR(50)) + '
					
					WHERE 
						(
							(R.ByCountry = 0 AND SP.CountryID = CA.CountryID)
							OR
							(R.ByCountry = 1 AND SP.CityID   = CA.CityID)
							OR
							(R.ByCountry = 2 AND SP.CountyID = CA.CountyID)
							OR
							(SC.ShippingCalculationTypeID <> 1 and isnull(SC.FixedPriceByRegion,0) <> 1)
						)
			  )
			  '
/* GEREKSİZ (eski bölge filtresi, yorumdaydı, çalışmıyor):
			  if @DBName='work1' or @DBName='b2bhizlikartus' or @DBName='b2bavrupaforklift' or @DBName='b2byolhanendustri' or @DBName='b2bolusum'
			  SET @SQL1 += '
			  AND ShippingCompany.ID IN (
    SELECT ShippingCompanyID
    FROM (
        SELECT 
            SC.ID AS ShippingCompanyID,
            SC.ShippingCalculationTypeID,

            ROW_NUMBER() OVER (
                PARTITION BY SC.ID
                ORDER BY 
                    CASE 
                        WHEN SP.CountyID = CA.CountyID THEN 3
                        WHEN SP.CityID = CA.CityID THEN 2
                        WHEN SP.CountryID = CA.CountryID THEN 1
                        ELSE 0
                    END DESC
            ) AS rn
        FROM ShippingCompany SC
        LEFT JOIN ShippingPrice SP 
            ON SP.ShippingCompanyID = SC.ID
        LEFT JOIN CustomerAddress CA
            ON CA.CustomerAddressID = ' + CAST(@AddressID AS NVARCHAR(50)) + '
    ) T
    WHERE 
        T.rn = 1
        OR T.ShippingCalculationTypeID <> 1
)

'
*/
	if not @ShippingCompanyID is null
	SET @SQL1 +=' and  ShippingCompany.ID='+Cast(@ShippingCompanyID as nvarchar)+''
 select @SQL1 += 'order by ShippingCompany.SortNo'
	Exec (@SQL1)
	/* GEREKSİZ: hata ayıklama satırı: select (@SQL1 ) */

END



/* TranType 2 : Desi ve hacimsel ağırlığa göre kargo firmalarını sabit ücret, desi ücreti, ücretsiz kargo limiti
   ve kapıda ödeme ayarlarıyla listeler.
   - @CountryID = 168 (Türkiye): @CityID verilirse il bazlı, verilmezse ülke bazlı desi fiyatı aranır.
   - Diğer ülkeler: ülke bazlı desi fiyatı.
   NOT: @Desi veya @DimensionalWeight NULL ise SQL metni NULL olur ve hiçbir şey dönmez. */
IF @Trantype=2
BEGIN

IF (@CountryID=168)
BEGIN
	SET @SQL1 = 'use ' + @DBNameQ +  
	'
	SELECT DISTINCT ShippingCompany.ID, ShippingCompany.TaxRatio,
	ShippingCompany.Name, ShippingCompany.ShippingCalculationTypeID,
	CAST(ROUND(('+CAST(@DimensionalWeight AS NVARCHAR)+'/CAST(ISNULL(DimensionalWeightDivider,1) as decimal(18,2)))+'+CAST(@Desi AS NVARCHAR)+',2) AS decimal(18,2))  AS Desi,
	1 as ShippingExchangePrice, 1 as ExchangePriceToChange, 1 as CurrencyID,	1 as CurrencyIDToChange,
	
	1 AS ExchangePrice,
	
	1 AS CurrencyTokenChanged,
	
	CAST(ShippingCompany.FixedPrice*(1+ISNULL(ShippingCompany.TaxRatio,0)/100) AS DECIMAL(18,2))  AS FixedPriceNormal, 
	
	CAST(ShippingCompany.FixedPrice*(1+ISNULL(ShippingCompany.TaxRatio,0)/100) AS DECIMAL(18,2)) AS FixedPrice,

	CAST(ShippingCompany.FreeShippingMinPrice AS DECIMAL(18,2)) AS FreeShippingMinPriceNormal,
	
		CAST(ShippingCompany.FreeShippingMinPrice AS DECIMAL(18,2)) AS FreeShippingMinPrice,
		


	CAST(MAX(ShippingPrice.Price ) AS DECIMAL(18,2)) as DesiPriceNormal,
	
	CAST(MAX(ShippingPrice.Price ) AS DECIMAL(18,2)) as DesiPrice,
	

	ShippingCompany.OnDeliveryCash, ShippingCompany.OnDeliveryCashChangeID, 
	ShippingCompany.OnDeliveryCashValue, ShippingCompany.OnDeliveryCreditCard, 
	ShippingCompany.OnDeliveryCreditCardValue, ShippingCompany.OnDeliveryCreditCardChangeID,ShippingCompany.CustomerPayment,ShippingCompany.[Description],ShippingCompany.OnDeliveryCashDescription,ShippingCompany.OnDeliveryCreditCardDescription,ShippingCompany.SortNo,Currency.CurrencyToken '
	SET @SQL2 ='
			FROM            .dbo.ShippingCompany 
			inner join Currency on ShippingCompany.CurrencyID=Currency.CurrencyID
			LEFT   JOIN
                         .dbo.ShippingPrice INNER JOIN
                         .dbo.Region ON .dbo.ShippingPrice.RegionID = .dbo.Region.ID ON .dbo.ShippingCompany.ID = .dbo.ShippingPrice.ShippingCompanyID       AND										Region.Deleted=0 '
                      
                     if  isnull(@CityID,0)<>0
                     BEGIN
                     SET @SQL2 +=  'AND CityID='+CAST(@CityID AS NVARCHAR)+'  '
                      END
					  else		
                       	SET @SQL2 +=  '
					    AND CountryID=168'
							/* NOT (mantık): Bu bölümdeki platform filtresi "not(...)" ile TERS çalışıyor: verilen platforma
							   UYMAYAN firmalar listeleniyor. Diğer prosedürlerde bu kontrol "not" olmadan kullanılıyor.
							   Bilinçli değilse düzeltilmeli. */
							SET @SQL2 +=  '
	and ROUND(('+CAST(@DimensionalWeight AS NVARCHAR)+'/CAST(ISNULL(DimensionalWeightDivider,1) as decimal(18,2)))+'+CAST(@Desi AS NVARCHAR)+',2) BETWEEN MinDesi AND MaxDesi
	
	
	WHERE ShippingCompany.Active=1 AND ShippingCompany.Deleted=0
	and	(isnull(ShippingCompany.PlatformID,0)=0 or not( ShippingCompany.PlatformID & ' + CAST( @PlatformID AS NVARCHAR (2))  +' = ShippingCompany.PlatformID) )
	AND
	(ShippingCompany.ShippingCalculationTypeID!=1 OR ShippingPrice.ID IS NOT NULL) '

	if not @ShippingCompanyID is null
	SET @SQL2 +=' AND  ShippingCompany.ID='+Cast(@ShippingCompanyID as nvarchar)+''

	SET @SQL2 +='
	GROUP BY ShippingCompany.SortNo,ShippingCompany.ID,ShippingCompany.TaxRatio,
	ShippingCompany.Name, ShippingCompany.ShippingCalculationTypeID,
	ShippingCompany.FixedPrice, ShippingCompany.FreeShippingMinPrice,
	 ShippingCompany.DimensionalWeightDivider,

	ShippingCompany.OnDeliveryCash, ShippingCompany.OnDeliveryCashChangeID, 
	ShippingCompany.OnDeliveryCashValue, ShippingCompany.OnDeliveryCreditCard, 
	ShippingCompany.OnDeliveryCreditCardValue, ShippingCompany.OnDeliveryCreditCardChangeID,ShippingCompany.CustomerPayment,[Description],OnDeliveryCashDescription,OnDeliveryCreditCardDescription,Currency.CurrencyToken
	Order by ShippingCompany.SortNo
	'
		Exec (@SQL1 + @SQL2)
		/* GEREKSİZ: hata ayıklama satırı: select (@SQL1 + @SQL2) */
END
ELSE
/* HATA (davranış korunmak için düzeltilmedi): Bu dalda @SQL2 hiç atanmıyor (NULL). Sondaki
   Exec (@SQL1 + @SQL2) NULL metin çalıştırır ve HİÇBİR ŞEY DÖNMEZ. Yani @CountryID 168 dışında (NULL dahil)
   TranType 2 her zaman boş kalır. Düzeltmek için Exec (@SQL1) yeterli ama bu davranış değişikliğidir. */
BEGIN	
	SET @SQL1 = 'use ' + @DBNameQ +  
		'
		SELECT DISTINCT ShippingCompany.ID, ShippingCompany.TaxRatio,
	ShippingCompany.Name, ShippingCompany.ShippingCalculationTypeID,
	CAST(ROUND(('+CAST(@DimensionalWeight AS NVARCHAR)+'/CAST(ISNULL(DimensionalWeightDivider,1) as decimal(18,2)))+'+CAST(@Desi AS NVARCHAR)+',2) AS decimal(18,2))  AS Desi,
	1 as ShippingExchangePrice, 1 as ExchangePriceToChange, 1 as CurrencyID,	1 as CurrencyIDToChange,
	
	1 AS ExchangePrice,
	
	1 AS CurrencyTokenChanged,
	
	CAST(ShippingCompany.FixedPrice*(1+ISNULL(ShippingCompany.TaxRatio,0)/100) AS DECIMAL(18,2))  AS FixedPriceNormal, 
	
	CAST(ShippingCompany.FixedPrice*(1+ISNULL(ShippingCompany.TaxRatio,0)/100) AS DECIMAL(18,2)) AS FixedPrice,

	CAST(ShippingCompany.FreeShippingMinPrice AS DECIMAL(18,2)) AS FreeShippingMinPriceNormal,
	
		CAST(ShippingCompany.FreeShippingMinPrice AS DECIMAL(18,2)) AS FreeShippingMinPrice,
		


	CAST(MAX(ShippingPrice.Price ) AS DECIMAL(18,2)) as DesiPriceNormal,ShippingCompany.CustomerPayment,
	
	CAST(MAX(ShippingPrice.Price ) AS DECIMAL(18,2)) as DesiPrice,
	

	ShippingCompany.OnDeliveryCash, ShippingCompany.OnDeliveryCashChangeID, 
	ShippingCompany.OnDeliveryCashValue, ShippingCompany.OnDeliveryCreditCard, 
	ShippingCompany.OnDeliveryCreditCardValue, ShippingCompany.OnDeliveryCreditCardChangeID,ShippingCompany.[Description],ShippingCompany.OnDeliveryCashDescription,ShippingCompany.OnDeliveryCreditCardDescription ,ShippingCompany.SortNo 
	FROM .dbo.ShippingCompany LEFT OUTER JOIN
                       ShippingPrice INNER JOIN
                       Region ON .dbo.ShippingPrice.RegionID = Region.ID ON ShippingCompany.ID = ShippingPrice.ShippingCompanyID 

                      AND Region.Deleted=0 AND CityID=0 AND CountryID='+CAST(@CountryID AS NVARCHAR)+' 
	and ROUND(('+CAST(@DimensionalWeight AS NVARCHAR)+'/CAST(ISNULL(DimensionalWeightDivider,1) as decimal(18,2)))+'+CAST(@Desi AS NVARCHAR)+',2) BETWEEN MinDesi AND MaxDesi
        
                      	
	WHERE ShippingCompany.Active=1 AND ShippingCompany.Deleted=0
		AND 
	(ShippingCompany.ShippingCalculationTypeID!=1 OR ShippingPrice.ID IS NOT NULL)
	GROUP BY ShippingCompany.SortNo,ShippingCompany.ID,ShippingCompany.TaxRatio,
	ShippingCompany.Name, ShippingCompany.ShippingCalculationTypeID,
	ShippingCompany.FixedPrice, ShippingCompany.FreeShippingMinPrice,
	 ShippingCompany.DimensionalWeightDivider,ShippingCompany.CustomerPayment,[Description],OnDeliveryCashDescription,OnDeliveryCreditCardDescription,
	
	ShippingCompany.OnDeliveryCash, ShippingCompany.OnDeliveryCashChangeID, 
	ShippingCompany.OnDeliveryCashValue, ShippingCompany.OnDeliveryCreditCard, 
	ShippingCompany.OnDeliveryCreditCardValue, ShippingCompany.OnDeliveryCreditCardChangeID
		Order by ShippingCompany.SortNo
	'

	Exec  (@SQL1 + @SQL2)
END

END



GO
